import AppKit
import CommanderCore
import Observation
import SwiftUI

@MainActor @Observable
final class Preferences {
    var showHidden: Bool { didSet { defaults.set(showHidden, forKey: "showHidden") } }
    var exactSizes: Bool { didSet { defaults.set(exactSizes, forKey: "exactSizes") } }
    var isoDates: Bool { didSet { defaults.set(isoDates, forKey: "isoDates") } }
    var editorPath: String { didSet { defaults.set(editorPath, forKey: "editorPath") } }
    var additionalEditors: [String] { didSet { defaults.set(additionalEditors, forKey: "additionalEditors") } }
    var editors: [String] { [editorPath] + additionalEditors.filter { $0 != editorPath } }
    var favoritePaths: [String] { didSet { defaults.set(favoritePaths, forKey: "favoritePaths") } }
    var foldersFirst: Bool { didSet { defaults.set(foldersFirst, forKey: "foldersFirst") } }
    var showParent: Bool { didSet { defaults.set(showParent, forKey: "showParent") } }
    var showToolbar: Bool { didSet { defaults.set(showToolbar, forKey: "showToolbar") } }
    var showStatusBar: Bool { didSet { defaults.set(showStatusBar, forKey: "showStatusBar") } }
    var showCommandBar: Bool { didSet { defaults.set(showCommandBar, forKey: "showCommandBar") } }
    var showCommandLine: Bool { didSet { defaults.set(showCommandLine, forKey: "showCommandLine") } }
    var autoSizeColumns: Bool { didSet { defaults.set(autoSizeColumns, forKey: "autoSizeColumns") } }
    var hiddenColumns: [String] { didSet { defaults.set(hiddenColumns, forKey: "hiddenColumns") } }
    var showOwnerColumn: Bool { didSet { defaults.set(showOwnerColumn, forKey: "showOwnerColumn") } }
    var showGroupColumn: Bool { didSet { defaults.set(showGroupColumn, forKey: "showGroupColumn") } }
    var showFolderSizes: Bool { didSet { defaults.set(showFolderSizes, forKey: "showFolderSizes") } }
    var commandBar: [String] { didSet { defaults.set(commandBar, forKey: "commandBar") } }
    var functionKeys: [String: Int] { didSet { defaults.set(functionKeys, forKey: "functionKeys") } }
    var archiveLimitGiB: Int { didSet { defaults.set(archiveLimitGiB, forKey: "archiveLimitGiB") } }
    var archiveLimitBytes: Int64? {
        archiveLimitGiB > 0 ? Int64(min(archiveLimitGiB, Int(Int64.max >> 30))) << 30 : nil
    }
    private let defaults = UserDefaults.standard

    init() {
        archiveLimitGiB = UserDefaults.standard.integer(forKey: "archiveLimitGiB")
        showHidden = UserDefaults.standard.bool(forKey: "showHidden")
        exactSizes = UserDefaults.standard.bool(forKey: "exactSizes")
        isoDates = UserDefaults.standard.bool(forKey: "isoDates")
        editorPath = UserDefaults.standard.string(forKey: "editorPath") ?? "/System/Applications/TextEdit.app"
        additionalEditors = UserDefaults.standard.stringArray(forKey: "additionalEditors") ?? []
        favoritePaths = UserDefaults.standard.stringArray(forKey: "favoritePaths") ?? []
        foldersFirst = UserDefaults.standard.object(forKey: "foldersFirst") as? Bool ?? true
        showParent = UserDefaults.standard.object(forKey: "showParent") as? Bool ?? true
        showToolbar = UserDefaults.standard.object(forKey: "showToolbar") as? Bool ?? true
        showStatusBar = UserDefaults.standard.object(forKey: "showStatusBar") as? Bool ?? true
        showCommandBar = UserDefaults.standard.object(forKey: "showCommandBar") as? Bool ?? true
        showCommandLine = UserDefaults.standard.object(forKey: "showCommandLine") as? Bool ?? true
        autoSizeColumns = UserDefaults.standard.object(forKey: "autoSizeColumns") as? Bool ?? true
        hiddenColumns = UserDefaults.standard.stringArray(forKey: "hiddenColumns") ?? []
        showOwnerColumn = UserDefaults.standard.bool(forKey: "showOwnerColumn")
        showGroupColumn = UserDefaults.standard.bool(forKey: "showGroupColumn")
        showFolderSizes = UserDefaults.standard.bool(forKey: "showFolderSizes")
        commandBar = UserDefaults.standard.stringArray(forKey: "commandBar") ?? FileCommand.standardBar.map(\.rawValue)
        functionKeys = (UserDefaults.standard.dictionary(forKey: "functionKeys") as? [String: Int] ?? [:])
            .filter { (0...12).contains($0.value) }
    }
}

@MainActor @Observable
final class FolderTab: Identifiable {
    struct Listing {
        let revision = UUID()
        let entries: [FileEntry]
        let indexByURL: [URL: Int]
        let totals: Totals

        init(entries: [FileEntry]) {
            self.entries = entries
            var indices: [URL: Int] = [:]
            indices.reserveCapacity(entries.count)
            for (index, entry) in entries.enumerated() { indices[entry.url] = index }
            indexByURL = indices
            totals = Totals(entries)
        }
    }

    struct Totals: Equatable {
        var bytes: Int64 = 0
        var files = 0
        var folders = 0

        init(_ entries: [FileEntry]) {
            for entry in entries {
                if entry.isDirectory { folders += 1 } else { files += 1; bytes += max(0, entry.size) }
            }
        }
    }

    private struct ListingKey: Equatable {
        let revision: UUID
        let query: String
        let sort: SortField
        let ascending: Bool
        let foldersFirst: Bool
    }

    let id = UUID()
    var directory: URL
    private(set) var remote: RemoteSession?
    private var localDirectory: URL?
    @ObservationIgnored private var localBack: [URL] = []
    var sessionDirectory: URL { localDirectory ?? directory }
    var location: FileLocation { fileLocation(directory) }

    func fileLocation(_ url: URL) -> FileLocation {
        if let remote, url.scheme == "commander-remote" { return .remote(remote, url.path.isEmpty ? "/" : url.path) }
        return .local(url)
    }

    var parentDirectory: URL {
        if let archive = remote?.archiveURL, directory.path == "/" { return archive.deletingLastPathComponent() }
        if let remote { return remote.url(RemotePath.parent(directory.path)) }
        return directory.deletingLastPathComponent()
    }
    var hasParentDirectory: Bool { directory.path != "/" || remote?.archiveURL != nil }

    /// Path for display and typing; inside an archive it starts with the archive file.
    func displayPath(_ url: URL) -> String {
        guard let archive = remote?.archiveURL, !url.isFileURL else { return url.path }
        return archive.path + (url.path == "/" ? "" : url.path)
    }

    func resolveDirectory(_ path: String) throws -> URL {
        if let remote, let archive = remote.archiveURL, path.hasPrefix("/") || path.hasPrefix("~") {
            if path == archive.path || path.hasPrefix(archive.path + "/") {
                return remote.url(try RemotePath.resolve("/" + path.dropFirst(archive.path.count)))
            }
            return try DirectoryReader.directory(at: path, relativeTo: sessionDirectory)
        }
        if let remote { return remote.url(try RemotePath.resolve(path, relativeTo: directory.path)) }
        return try DirectoryReader.directory(at: path, relativeTo: directory)
    }
    var entries: [FileEntry] = [] { didSet { entriesRevision = UUID() } }
    @ObservationIgnored private var entriesRevision = UUID()
    var contentsRevision: UUID { entriesRevision }
    @ObservationIgnored private var listingCache: (ListingKey, Listing)?
    var selection: Set<URL> = []
    private(set) var savedSelection: Set<URL> = []
    /// Sizes counted on request with the space bar; they last until the panel leaves the folder.
    private(set) var folderSizes: [URL: DirectorySizeReport] = [:]
    private(set) var measuredFolders: [URL] = []
    @ObservationIgnored private var sizeCancellation: DirectorySizeCancellation?
    private(set) var namePrefix = ""
    private(set) var nameMatched = true
    @ObservationIgnored var gridFocused = false
    var query = ""
    var filterVisible = false
    var parentSelected = false
    var sort: SortField = .name
    var ascending = true
    var iconView = false
    /// Opens the editor on a row of the visible list.
    @ObservationIgnored var renameInList: ((FileEntry) -> Bool)?
    var folderTreeVisible = false
    private(set) var recursiveFiles = false
    private(set) var recursiveSkipped = 0
    var pinned = false
    var foldersFirst = true
    var showParent = true
    var cursorURL: URL?
    @ObservationIgnored var pendingCursor: URL?
    var hasParentRow: Bool { showParent && !recursiveFiles && hasParentDirectory }
    var loading = false
    var error: String?
    var back: [URL] = []
    var forward: [URL] = []
    private var generation = UUID()
    private var pendingRefresh: Bool?
    @ObservationIgnored private var readTask: Task<(entries: [FileEntry], skipped: Int), any Error>?

    init(directory: URL) {
        self.directory = directory
        parentSelected = directory.path != "/"
    }

    deinit { readTask?.cancel(); sizeCancellation?.cancel() }

    var listing: Listing {
        let source = entries
        let key = ListingKey(revision: entriesRevision, query: query, sort: sort, ascending: ascending, foldersFirst: foldersFirst)
        if let (cachedKey, cached) = listingCache, cachedKey == key { return cached }
        let matching = key.query.isEmpty ? source : source.filter { $0.name.localizedStandardContains(key.query) }
        let sorted = DirectoryReader.sorted(matching, by: key.sort, ascending: key.ascending, foldersFirst: key.foldersFirst)
        let listing = Listing(entries: sorted)
        listingCache = (key, listing)
        return listing
    }

    var visibleEntries: [FileEntry] { listing.entries }

    func endNameSearch() {
        if !namePrefix.isEmpty { namePrefix = "" }
    }

    func handleNameSearch(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
        guard flags.subtracting(.shift).isEmpty else {
            endNameSearch()
            return false
        }
        switch event.keyCode {
        case 53 where flags.isEmpty: // Escape
            endNameSearch()
            return true
        case 51 where flags.isEmpty && !namePrefix.isEmpty: // Backspace
            namePrefix.removeLast()
        default:
            guard let text = event.characters, !text.isEmpty,
                  !text.unicodeScalars.contains(where: {
                      CharacterSet.controlCharacters.contains($0) || (0xF700...0xF8FF).contains($0.value)
                  }) else {
                endNameSearch()
                return false
            }
            // Keep the commander's selection shortcuts available before typing a name.
            if namePrefix.isEmpty && [" ", "+", "-", "*", "/"].contains(text) { return false }
            namePrefix += text
        }
        selectFirstNameMatch()
        return true
    }

    private func selectFirstNameMatch() {
        guard !namePrefix.isEmpty else { nameMatched = true; return }
        let match = visibleEntries.first {
            $0.name.range(of: namePrefix, options: [.anchored, .caseInsensitive, .diacriticInsensitive]) != nil
        }
        nameMatched = match != nil
        if let match { moveCursor(to: match.url) }
    }

    var cursorEntry: FileEntry? {
        guard !parentSelected, let cursorURL, let index = listing.indexByURL[cursorURL] else { return nil }
        return listing.entries[index]
    }

    func moveCursor(to url: URL?) {
        cursorURL = url
        parentSelected = url == nil && hasParentRow
    }

    func keepCursorVisible() {
        guard !parentSelected, cursorEntry == nil else { return }
        moveCursor(to: visibleEntries.first?.url)
    }

    // The first URL decides whether the whole run is marked or unmarked.
    func flipMarks(_ urls: [URL]) {
        guard let first = urls.first else { return }
        if selection.contains(first) { selection.subtract(urls) } else { selection.formUnion(urls) }
    }

    func markAndAdvance() {
        let listing = listing
        let index = parentSelected ? -1 : cursorURL.flatMap { listing.indexByURL[$0] } ?? -1
        if listing.entries.indices.contains(index) { flipMarks([listing.entries[index].url]) }
        if listing.entries.indices.contains(index + 1) { moveCursor(to: listing.entries[index + 1].url) }
    }

    func saveSelection() { if !selection.isEmpty { savedSelection = selection } }
    func restoreSelection() { selection = savedSelection.intersection(listing.indexByURL.keys) }

    func measureFolder(_ url: URL) {
        guard !measuredFolders.contains(url) else { return }
        folderSizes[url] = nil
        measuredFolders.append(url)
        if sizeCancellation == nil { measureNextFolder() }
    }

    private func measureNextFolder() {
        guard let url = measuredFolders.first else { return }
        let cancellation = DirectorySizeCancellation()
        sizeCancellation = cancellation
        Task { [weak self] in
            let result = await Task.detached(priority: .utility) {
                DirectorySizeService.measure([url], cancellation: cancellation)
            }.value
            guard let self, sizeCancellation === cancellation else { return }
            sizeCancellation = nil
            measuredFolders.removeFirst()
            folderSizes[url] = result
            measureNextFolder()
        }
    }

    /// Totals for the panel footer; counted folders add their contents.
    var totals: (marked: Totals, all: Totals) {
        var marked = Totals(selection.isEmpty ? [] : selectedEntries)
        var all = listing.totals
        for (url, report) in folderSizes where listing.indexByURL[url] != nil {
            all.bytes += report.logicalBytes
            if selection.contains(url) { marked.bytes += report.logicalBytes }
        }
        return (marked, all)
    }

    /// Marked entries, or the entry under the cursor when nothing is marked.
    var selectedEntries: [FileEntry] {
        guard !selection.isEmpty else { return cursorEntry.map { [$0] } ?? [] }
        let listing = listing
        if selection.count > listing.entries.count / 2 {
            return listing.entries.filter { selection.contains($0.url) }
        }
        return selection.compactMap { listing.indexByURL[$0] }.sorted().map { listing.entries[$0] }
    }

    var presentation: TabPresentation {
        get { TabPresentation(sort: sort, ascending: ascending, iconView: iconView, pinned: pinned) }
        set { sort = newValue.sort; ascending = newValue.ascending; iconView = newValue.iconView; pinned = newValue.pinned }
    }

    func refresh(showHidden: Bool) {
        if loading { pendingRefresh = showHidden; return }
        let token = UUID()
        generation = token
        loading = true
        let location = directory
        let recursiveFiles = recursiveFiles
        let provider: any FileSource = remote.map { $0 as any FileSource } ?? LocalFileSource()
        let read = Task.detached(priority: recursiveFiles ? .utility : .userInitiated) {
            if recursiveFiles {
                let result = try DirectoryReader.readRecursiveFiles(location, showHidden: showHidden)
                return (entries: result.entries, skipped: result.skipped)
            }
            return (entries: try provider.entries(in: location, showHidden: showHidden), skipped: 0)
        }
        readTask = read
        Task { [weak self] in
            let result = await read.result
            guard let self, self.generation == token else { return }
            readTask = nil
            loading = false
            switch result {
            case .success(let listing):
                let previous = visibleEntries.map(\.url)
                entries = listing.entries
                recursiveSkipped = listing.skipped
                let present = Set(listing.entries.map(\.url))
                if folderSizes.keys.contains(where: { !present.contains($0) }) { folderSizes = folderSizes.filter { present.contains($0.key) } }
                let reconciled = DirectorySelection(selected: selection, cursor: cursorURL, parentSelected: parentSelected,
                                                     previousURLs: previous, visibleURLs: visibleEntries.map(\.url), hasParent: hasParentRow)
                selection = reconciled.selected
                cursorURL = reconciled.cursor
                parentSelected = reconciled.parentSelected
                placePendingCursor()
                if !namePrefix.isEmpty { selectFirstNameMatch() }
                error = nil
            case .failure(let failure):
                endNameSearch()
                entries = []
                recursiveSkipped = 0
                selection = []
                moveCursor(to: nil)
                error = failure.localizedDescription
            }
            if let next = pendingRefresh {
                pendingRefresh = nil
                refresh(showHidden: next)
            }
        }
    }

    private func placePendingCursor() {
        guard let target = pendingCursor else { return }
        // Listings can report /private/tmp for /tmp, so a plain folder is matched by name.
        let match = visibleEntries.first {
            recursiveFiles ? $0.url.path == target.path : $0.name == target.lastPathComponent
        }
        if let match { moveCursor(to: match.url) }
        else if pendingRefresh != nil { return }
        pendingCursor = nil
    }

    func setRecursiveFiles(_ enabled: Bool, showHidden: Bool) {
        guard remote == nil, enabled != recursiveFiles else { return }
        resetListing()
        recursiveFiles = enabled
        parentSelected = hasParentRow
        refresh(showHidden: showHidden)
    }

    func navigate(_ url: URL, showHidden: Bool, recordHistory: Bool = true, cursor: URL? = nil) {
        if url.isFileURL, let source = remote {
            let local = sessionDirectory
            let target = url.standardizedFileURL
            var origin: URL?
            back = []
            if let archive = source.archiveURL {
                back = localBack + (target.path == local.path ? [] : [local])
                if target.path == archive.deletingLastPathComponent().standardizedFileURL.path { origin = archive }
            }
            remote = nil
            localDirectory = nil
            localBack = []
            forward = []
            directory = target
            navigate(url, showHidden: showHidden, recordHistory: false, cursor: cursor ?? origin)
            return
        }
        if !url.isFileURL {
            guard let remote, url.host == remote.url("/").host else { return }
        }
        if recordHistory && directory != url {
            back.append(directory)
            forward = []
        }
        let target = url.isFileURL ? url.standardizedFileURL : url
        // Going up leaves the cursor on the folder just left.
        let parent = url.isFileURL ? parentDirectory.standardizedFileURL : parentDirectory
        let origin = directory.path != "/" && target.path == parent.path ? directory : nil
        resetListing()
        pendingCursor = cursor ?? origin
        directory = target
        recursiveFiles = false
        query = ""
        parentSelected = hasParentRow
        refresh(showHidden: showHidden)
    }

    func connect(_ session: RemoteSession, path: String, items: [RemoteItem], showHidden: Bool) {
        if remote == nil { localDirectory = directory; localBack = back }
        resetListing()
        remote = session
        // Going back from an archive returns to the local folder.
        back = session.archiveURL == nil ? [] : [sessionDirectory]
        forward = []
        query = ""
        recursiveFiles = false
        directory = session.url(path)
        entries = items.filter { showHidden || !$0.name.hasPrefix(".") }.compactMap { try? FileEntry(session: session, directory: path, item: $0) }
        moveCursor(to: hasParentRow ? nil : visibleEntries.first?.url)
    }

    func disconnect(showHidden: Bool) {
        guard remote != nil else { return }
        navigate(sessionDirectory, showHidden: showHidden, recordHistory: false)
    }

    private func resetListing() {
        endNameSearch()
        generation = UUID()
        readTask?.cancel()
        readTask = nil
        loading = false
        pendingRefresh = nil
        recursiveSkipped = 0
        error = nil
        selection = []
        savedSelection = []
        sizeCancellation?.cancel()
        sizeCancellation = nil
        measuredFolders = []
        folderSizes = [:]
        cursorURL = nil
        pendingCursor = nil
        entries = []
    }

    func goBack(showHidden: Bool) {
        guard let previous = back.popLast() else { return }
        forward.append(directory)
        navigate(previous, showHidden: showHidden, recordHistory: false)
    }

    func goForward(showHidden: Bool) {
        guard let next = forward.popLast() else { return }
        back.append(directory)
        navigate(next, showHidden: showHidden, recordHistory: false)
    }

    func setSort(_ field: SortField) {
        if sort == field { ascending.toggle() } else { sort = field; ascending = true }
    }
}

@MainActor @Observable
final class PaneState {
    var tabs: [FolderTab]
    var selectedID: UUID
    var current: FolderTab { tabs.first { $0.id == selectedID } ?? tabs[0] }

    init(paths: [String]) {
        let initialTabs = (paths.isEmpty ? [FileManager.default.homeDirectoryForCurrentUser.path] : paths).map {
            let location = URL(fileURLWithPath: $0)
            return FolderTab(directory: (try? DirectoryReader.directory(at: location.path, relativeTo: location)) ?? FileManager.default.homeDirectoryForCurrentUser)
        }
        tabs = initialTabs
        selectedID = initialTabs[0].id
    }

    func addTab(showHidden: Bool, url: URL? = nil) {
        let previous = current
        let destination = url ?? previous.directory
        let tab = FolderTab(directory: previous.sessionDirectory)
        tab.presentation = current.presentation
        tab.pinned = false
        tab.foldersFirst = current.foldersFirst
        tab.showParent = current.showParent
        tabs.append(tab)
        selectedID = tab.id
        if let remote = previous.remote, !destination.isFileURL {
            tab.connect(remote, path: destination.path, items: [], showHidden: showHidden)
            tab.refresh(showHidden: showHidden)
        } else {
            tab.navigate(destination, showHidden: showHidden, recordHistory: false)
        }
    }

    func closeTab(_ id: UUID) {
        guard tabs.count > 1, let index = tabs.firstIndex(where: { $0.id == id }), !tabs[index].pinned else { return }
        tabs.remove(at: index)
        if selectedID == id { selectedID = tabs[min(index, tabs.count - 1)].id }
    }

    func cycleTab(_ direction: Int) {
        let index = tabs.firstIndex { $0.id == selectedID } ?? 0
        selectedID = tabs[(index + direction % tabs.count + tabs.count) % tabs.count].id
    }

    func closeOtherTabs(keeping id: UUID) {
        guard tabs.contains(where: { $0.id == id }) else { return }
        tabs.removeAll { $0.id != id && !$0.pinned }
        selectedID = id
    }

    func restorePresentations(_ presentations: [TabPresentation]?) {
        for (tab, presentation) in zip(tabs, presentations ?? []) { tab.presentation = presentation }
    }
}

@MainActor @Observable
final class CommanderModel {
    @ObservationIgnored weak var mainWindow: NSWindow?
    @ObservationIgnored weak var queueWindow: NSWindow?
    @ObservationIgnored var folderObservation: FolderObservation?
    var left: PaneState
    var right: PaneState
    var activeLeft = true
    var focusRequest = 0
    var pathFocusRequest = 0
    var busy = false
    var operationTitle = ""
    var transferProgress: TransferProgress?
    var transferStarted = Date()
    var transferPausedAt: Date?
    var transferStopping = false
    var transferManagerRequest = 0
    var activeTransfer: QueuedTransfer?
    var transferConflict: TransferConflict?
    var transferRecovery: TransferRecovery?
    private(set) var transferQueue: [QueuedTransfer] = []
    var transferQueueStorageIssue: String?
    @ObservationIgnored private(set) var transferQueueStore: TransferQueueStore?
    var transferHistory: [FinishedTransfer] = []
    var transferQueuePaused = false
    @ObservationIgnored weak var leftDriveAnchor: NSView?
    @ObservationIgnored weak var rightDriveAnchor: NSView?
    @ObservationIgnored var mergingFolders: [URL: MergingFolder] = [:]
    @ObservationIgnored var conflictAnswers: [UUID: ConflictAnswer] = [:]
    @ObservationIgnored var riskyNames: RiskyNames?
    @ObservationIgnored var planningGroups: Set<UUID> = []
    @ObservationIgnored var transferExecutor: TransferExecutor = { job, cancellation, checkpoint, progress in
        FileOperations.transfer(job.sources, to: job.destination, kind: job.kind, collision: job.collision,
                                verifyCopy: job.verifyCopy, cancellation: cancellation,
                                expectedDestination: job.mergeDestination, nameMask: job.nameMask, beforeItem: checkpoint, progress: progress)
    }
    @ObservationIgnored var transferCancellation: TransferCancellation?
    @ObservationIgnored var terminateAfterTransfer = false
    var message = "Připraveno"
    var alertMessage: String?
    var previewURL: URL?
    var showSearch = false
    var showBookmarks = false
    var sizeRequest: FolderSizeRequest?
    var mergeRequest: FolderMergeRequest?
    var showCommandBarEditor = false
    var checksumRequest: ChecksumRequest?
    var manifestRequest: ManifestRequest?
    var comparisonRequest: FolderComparisonRequest?
    var showFolderSync = false
    var archiveRequest: ArchiveRequest?
    var filePartsRequest: FilePartsRequest?
    var fileMetadataRequest: FileMetadataRequest?
    var filePropertiesRequest: FilePropertiesRequest?
    var showOperationHistory = false
    var showUserCommands = false
    var operationHistory = OperationLog.load()
    var undoRename: RenameUndo?
    var batchRenameRequest: BatchRenameRequest?
    var showServers = false
    var sourceManager: SourceManager?
    var showRemoteEdits = false
    var emailComposer: EmailComposer?
    var serverProfiles = ServerProfiles.load()
    var remoteEdits: [RemoteFiles.Edit] = []
    var terminalVisible = false
    var terminal: CommanderTerminal?
    var singlePanel = false
    var quickView = false
    var commandText = ""
    var commandFocusRequest = 0
    @ObservationIgnored var commandHistory = CommandHistory()
    @ObservationIgnored var commandLineFocused = false
    var preferences = Preferences()
    var active: PaneState { activeLeft ? left : right }
    var other: PaneState { activeLeft ? right : left }
    var tab: FolderTab { active.current }
    var selected: [FileEntry] { tab.selectedEntries }

    var session: SavedSession {
        SavedSession(left: left.tabs.map { $0.sessionDirectory.path }, right: right.tabs.map { $0.sessionDirectory.path },
                     leftIndex: left.tabs.firstIndex { $0.id == left.selectedID } ?? 0,
                     rightIndex: right.tabs.firstIndex { $0.id == right.selectedID } ?? 0,
                     leftViews: left.tabs.map(\.presentation), rightViews: right.tabs.map(\.presentation), activeLeft: activeLeft)
    }

    let windowSlot: Int
    private var sessionKey: String { Self.sessionKey(windowSlot) }
    private static func sessionKey(_ slot: Int) -> String { slot == 0 ? "session" : "session.window.\(slot)" }

    init(queueStore: TransferQueueStore? = nil, windowSlot: Int = 0) {
        self.windowSlot = windowSlot
        let saved = UserDefaults.standard.data(forKey: Self.sessionKey(windowSlot)).flatMap { try? JSONDecoder().decode(SavedSession.self, from: $0) }
        left = PaneState(paths: saved?.left ?? [])
        right = PaneState(paths: saved?.right ?? [])
        if let saved {
            left.restorePresentations(saved.leftViews)
            right.restorePresentations(saved.rightViews)
            activeLeft = saved.activeLeft ?? true
            left.selectedID = left.tabs[min(max(saved.leftIndex, 0), left.tabs.count - 1)].id
            right.selectedID = right.tabs[min(max(saved.rightIndex, 0), right.tabs.count - 1)].id
        }
        if let queueStore {
            do {
                let saved = try queueStore.restore()
                transferQueue = saved.waiting
                transferRecovery = saved.active
                transferQueuePaused = !transferQueue.isEmpty || transferRecovery != nil
                transferQueueStore = queueStore
                if transferQueuePaused { message = "Obnovená fronta čeká na spuštění." }
            } catch {
                transferQueueStorageIssue = "Uloženou frontu nelze načíst. Nové dávky zůstanou v paměti. \(error.localizedDescription)"
            }
        }
    }

    func saveWaitingTransfers(_ waiting: [QueuedTransfer], beginning job: QueuedTransfer? = nil, resolvingRecovery: Bool = false) -> Bool {
        if let transferQueueStore {
            do {
                if let job { try transferQueueStore.begin(job, waiting: waiting) }
                else if resolvingRecovery { try transferQueueStore.resolveRecovery(waiting: waiting) }
                else { try transferQueueStore.save(waiting) }
                transferQueueStorageIssue = nil
            } catch {
                transferQueuePaused = true
                transferQueueStorageIssue = "Změnu fronty se nepodařilo uložit. \(error.localizedDescription)"
                return false
            }
        }
        transferQueue = waiting
        return true
    }

    func saveSession() {
        if let data = try? JSONEncoder().encode(session) { UserDefaults.standard.set(data, forKey: sessionKey) }
    }

    func refreshAll() {
        for folder in left.tabs + right.tabs {
            folder.foldersFirst = preferences.foldersFirst
            folder.showParent = preferences.showParent
            folder.refresh(showHidden: preferences.showHidden)
        }
    }

    func open(_ item: FileEntry, in folder: FolderTab? = nil) {
        let folder = folder ?? tab
        if item.isDirectory {
            folder.navigate(item.url, showHidden: preferences.showHidden)
        } else if let remote = folder.remote {
            fetchRemoteFile(remote, path: item.url.path, action: .open)
        } else if !item.isSymbolicLink, ArchiveFormat(fileName: item.name) != nil {
            openArchive(item.url, in: folder)
        } else if !NSWorkspace.shared.open(item.url) {
            alertMessage = "Soubor se nepodařilo otevřít: \(item.name)"
        }
    }

    func openSelected() { if let item = cursorEntry { open(item) } }

    func preview() {
        guard let item = cursorEntry else { message = "Vyberte položku pro náhled."; return }
        if let remote = tab.remote { fetchRemoteFile(remote, path: item.url.path, action: .preview); return }
        previewURL = item.url
    }

    func edit() {
        if let remote = tab.remote {
            guard !remote.isReadOnly else { return }
            if let item = selected.first(where: { !$0.isDirectory && !$0.isSymbolicLink }) {
                fetchRemoteFile(remote, path: item.url.path, action: .edit)
            }
            return
        }
        edit(using: preferences.editorPath)
    }

    func edit(using path: String) {
        guard tab.remote == nil else { return }
        let files = selected.filter { !$0.isDirectory }.map(\.url)
        guard !files.isEmpty else { message = "Vyberte soubor k úpravě."; return }
        open(files, inEditor: path)
    }

    private func open(_ files: [URL], inEditor path: String) {
        let editor = URL(fileURLWithPath: path)
        NSWorkspace.shared.open(files, withApplicationAt: editor, configuration: .init()) { _, error in
            if let error { Task { @MainActor in self.alertMessage = error.localizedDescription } }
        }
    }

    func prompt(_ title: String, detail: String, initial: String, action: String) -> String? {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        alert.addButton(withTitle: action)
        alert.addButton(withTitle: "Zrušit")
        let field = NSTextField(string: initial)
        field.frame = NSRect(x: 0, y: 0, width: 420, height: 24)
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        return alert.runModal() == .alertFirstButtonReturn ? field.stringValue : nil
    }

    func confirm(_ title: String, detail: String, action: String, destructive: Bool = false, cancelByDefault: Bool = false) -> Bool {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        alert.alertStyle = destructive ? .warning : .informational
        alert.addButton(withTitle: action)
        alert.addButton(withTitle: "Zrušit")
        if destructive { alert.buttons[0].hasDestructiveAction = true }
        if cancelByDefault {
            // Return cancels, the invisible button does the same for Escape.
            let cancel = alert.buttons[1]
            alert.buttons[0].keyEquivalent = ""
            cancel.keyEquivalent = "\r"
            let escape = NSButton(title: "", target: cancel, action: #selector(NSButton.performClick(_:)))
            escape.frame = .zero
            escape.isTransparent = true
            escape.refusesFirstResponder = true
            escape.setAccessibilityElement(false)
            escape.keyEquivalent = "\u{1b}"
            alert.accessoryView = escape
            alert.window.initialFirstResponder = cancel
        }
        return alert.runModal() == .alertFirstButtonReturn
    }

    func run(_ title: String, work: @escaping @Sendable () throws -> OperationReport) {
        guard !busy else { return }
        busy = true
        operationTitle = title
        message = title
        Task {
            let result = await Task.detached(priority: .userInitiated) { Result { try work() } }.value
            busy = false
            if case .success(let report) = result { unmark(report.completed) }
            refreshAll()
            switch result {
            case .success(let report):
                recordOperation(title, report: report)
                message = "\(title): hotovo (\(report.completed.count))"
                if !report.failures.isEmpty {
                    alertMessage = "Dokončeno: \(report.completed.count). Chyby: \(report.failures.count).\n\n" + report.failures.joined(separator: "\n")
                }
            case .failure(let error):
                recordOperation(title, summary: "Chyba", details: [error.localizedDescription])
                message = "Operace selhala"
                alertMessage = error.localizedDescription
            }
            runNextTransfer()
        }
    }

    /// Processed files lose their mark, skipped and failed ones keep it.
    func unmark(_ urls: [URL]) {
        for folder in left.tabs + right.tabs where !folder.selection.isEmpty { folder.selection.subtract(urls) }
    }

    func transfer(_ kind: TransferKind, inSameFolder: Bool = false) {
        if inSameFolder { guard tab.remote == nil else { message = "Kopírování ve stejné složce funguje jen v místní složce."; return } }
        else if tab.remote != nil || other.current.remote != nil { transferRemote(kind); return }
        guard canAddTransfer, !selected.isEmpty else { return }
        let sources = selected.map(\.url)
        let names = sources.map(\.lastPathComponent)
        let base = inSameFolder ? tab.directory : other.current.directory
        let title = kind == .copy ? "Kopírování" : "Přesun"
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = "Počet položek: \(sources.count). Cílová složka, případně s novým názvem nebo maskou jako *.bak:"
        alert.addButton(withTitle: busy || transferQueuePaused ? "Zařadit do fronty" : (kind == .copy ? "Kopírovat" : "Přesunout"))
        alert.addButton(withTitle: "Zrušit")
        let queueButton = alert.addButton(withTitle: "Zařadit a otevřít frontu [F2]")
        queueButton.keyEquivalent = "\u{F705}"
        queueButton.keyEquivalentModifierMask = []
        let offset: CGFloat = kind == .copy ? 30 : 0
        let field = NSTextField(string: inSameFolder ? (names.count == 1 ? names[0] : "*.*") : base.path)
        field.frame = NSRect(x: 0, y: 58 + offset, width: 440, height: 24)
        let label = NSTextField(labelWithString: "Při shodě názvu:")
        label.frame = NSRect(x: 0, y: 31 + offset, width: 440, height: 20)
        let choice = NSPopUpButton(frame: NSRect(x: 0, y: offset, width: 440, height: 27))
        choice.addItems(withTitles: ["Zeptat se u každé kolize", "Přeskočit existující", "Ponechat obě – přidat číslo do názvu",
                                     "Nahradit existující soubory", "Nahradit jen starší soubory"])
        choice.toolTip = "Nahrazené soubory nejdou do Koše."
        choice.setAccessibilityLabel("Postup při shodě názvu")
        let accessory = NSView(frame: NSRect(x: 0, y: 0, width: 440, height: 82 + offset))
        for view in [field, label, choice] { accessory.addSubview(view) }
        let verify = NSButton(checkboxWithTitle: "Ověřit obsah kopie před dokončením", target: nil, action: nil)
        if kind == .copy {
            verify.frame = NSRect(x: 0, y: 0, width: 440, height: 24)
            verify.toolTip = "Po kopírování přečte zdroj i dočasnou kopii. U velkých souborů přenos potrvá déle."
            accessory.addSubview(verify)
        }
        alert.accessoryView = accessory
        alert.window.initialFirstResponder = field
        let response = alert.runModal()
        guard response == .alertFirstButtonReturn || response == .alertThirdButtonReturn else { return }
        do {
            let (destination, mask) = try TransferNameMask.destination(field.stringValue, relativeTo: base, names: names)
            tab.saveSelection()
            let policies: [(TransferCollision, ConflictAnswer?)] = [(.ask, nil), (.skip, nil), (.keepBoth, nil), (.ask, .replace), (.ask, .replaceOlder)]
            let (collision, answer) = policies[max(0, choice.indexOfSelectedItem)]
            let verifyCopy = kind == .copy && verify.state == .on
            if mask == nil { startMergingTransfer(sources, to: destination, kind: kind, collision: collision, verifyCopy: verifyCopy, answer: answer) }
            else { startTransfer(sources, to: destination, kind: kind, collision: collision, verifyCopy: verifyCopy, nameMask: mask, answer: answer) }
            if response == .alertThirdButtonReturn { transferManagerRequest += 1 }
        } catch { alertMessage = error.localizedDescription }
    }

    func newItem(directory: Bool) {
        guard !busy, tab.remote?.isReadOnly != true else { return }
        let location = tab.directory
        let title = directory ? "Nová složka" : "Nový soubor"
        if let remote = tab.remote {
            guard let name = prompt(title, detail: tab.location.display, initial: "", action: "Vytvořit") else { return }
            run(title) {
                try RemoteFiles.create(remote, in: location.path, name: name, folder: directory)
                var report = OperationReport()
                report.completed = [remote.url(try RemotePath.child(location.path, name))]
                return report
            }
            return
        }
        let detail = directory ? location.path + "\n\nLomítko vytvoří vnořené složky, | odděluje více složek." : location.path
        guard let name = prompt(title, detail: detail, initial: "", action: "Vytvořit") else { return }
        if directory, let first = name.split(whereSeparator: { "/|".contains($0) }).first {
            tab.pendingCursor = location.appendingPathComponent(String(first))
        }
        run(title) {
            var report = OperationReport()
            if directory { report.completed = try FileOperations.createDirectories(name, in: location) }
            else {
                try FileOperations.createFile(named: name, in: location)
                report.completed = [location.appendingPathComponent(name)]
            }
            return report
        }
    }

    /// Opens an existing file of that name instead of refusing it.
    func newTextFile() {
        guard !busy else { return }
        guard tab.remote == nil else { message = "Nový textový soubor lze vytvořit jen v místní složce."; return }
        let folder = tab
        let location = tab.directory
        guard let name = prompt("Nový textový soubor", detail: location.path, initial: "", action: "Upravit") else { return }
        let file = location.appendingPathComponent(name)
        do {
            if !FileOperations.exists(file) {
                try FileOperations.createFile(named: name, in: location)
                var report = OperationReport()
                report.completed = [file]
                recordOperation("Nový soubor", report: report)
                folder.pendingCursor = file
                refreshAll()
            } else if try FileEntry(url: file).isDirectory { throw CommanderError.message("\(name) je složka.") }
            open([file], inEditor: preferences.editorPath)
        } catch { alertMessage = error.localizedDescription }
    }

    func rename() {
        guard !busy, tab.remote?.isReadOnly != true, let item = cursorEntry else { return }
        if !tab.iconView, tab.renameInList?(item) == true { return }
        guard let name = prompt("Přejmenovat", detail: item.url.path, initial: item.name, action: "Přejmenovat") else { return }
        rename(item, to: name)
    }

    func rename(_ item: FileEntry, to name: String) {
        guard !busy else { message = "Probíhá jiná operace, název se nezměnil."; return }
        if let remote = tab.remote {
            tab.pendingCursor = item.url.deletingLastPathComponent().appendingPathComponent(name)
            run("Přejmenování na serveru") {
                try RemoteFiles.rename(remote, path: item.url.path, to: name)
                var report = OperationReport(); report.completed = [item.url]; return report
            }
            return
        }
        renameWithUndo(item.url, to: name)
    }

    func trash() {
        guard !busy, tab.remote?.isReadOnly != true, !selected.isEmpty else { return }
        let sources = selected.map(\.url)
        if let remote = tab.remote {
            guard confirm("Smazat ze serveru?", detail: "Serverové mazání je trvalé. Vybrané položky: \(sources.count)",
                          action: "Smazat", destructive: true) else { return }
            tab.saveSelection()
            run("Smazání na serveru") { try RemoteFiles.delete(remote, paths: sources.map(\.path)) }
            return
        }
        guard confirm("Přesunout do Koše?", detail: "Vybrané položky: \(sources.count)\n\n" + sources.prefix(8).map(\.lastPathComponent).joined(separator: "\n"), action: "Do Koše", destructive: true) else { return }
        tab.saveSelection()
        run("Přesun do Koše") { FileOperations.trash(sources) }
    }

    func deletePermanently() {
        guard tab.remote == nil else { trash(); return }
        guard !busy, !selected.isEmpty else { return }
        let sources = selected.map(\.url)
        let names = sources.prefix(8).map(\.lastPathComponent) + (sources.count > 8 ? ["…"] : [])
        guard confirm("Trvale smazat?", detail: "Položky se smažou mimo Koš a nepůjde je vrátit. Vybrané položky: \(sources.count)\n\n" + names.joined(separator: "\n"),
                      action: "Trvale smazat", destructive: true, cancelByDefault: true) else { return }
        tab.saveSelection()
        run("Trvalé smazání") { FileOperations.delete(sources) }
    }

    var canPackArchives: Bool { !busy && tab.remote == nil && other.current.remote == nil && !selected.isEmpty }
    var selectedArchive: FileEntry? {
        guard !busy, tab.remote == nil, selected.count == 1, let item = selected.first,
              !item.isDirectory, !item.isSymbolicLink, ArchiveFormat(fileName: item.name) != nil else { return nil }
        return item
    }
    var canUnpackArchive: Bool { selectedArchive != nil && other.current.remote == nil }

    func openArchive(_ archive: URL, in folder: FolderTab) {
        let origin = folder.directory
        let limit = preferences.archiveLimitBytes
        let status = "Načítám archiv…"
        if !busy { message = status }
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                Result { try RemoteSession(archive: archive, maximumBytes: limit) }
            }.value
            if message == status { message = "Připraveno" }
            // The panel may have moved elsewhere while the archive was being read.
            guard folder.directory == origin else { return }
            do {
                var session = try result.get()
                if session.needsArchivePassword {
                    guard let password = askArchivePassword(archive.lastPathComponent) else { return }
                    if !password.isEmpty { session = try session.unlocked(with: password) }
                }
                folder.connect(session, path: "/", items: [], showHidden: preferences.showHidden)
                folder.refresh(showHidden: preferences.showHidden)
            } catch { alertMessage = error.localizedDescription }
        }
    }

    private func askArchivePassword(_ name: String) -> String? {
        let alert = NSAlert()
        alert.messageText = "Archiv je chráněný heslem"
        alert.informativeText = "\(name)\nBez hesla půjde zobrazit jen seznam souborů."
        alert.addButton(withTitle: "Otevřít")
        alert.addButton(withTitle: "Zrušit")
        let field = archivePasswordField("Heslo archivu")
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        return alert.runModal() == .alertFirstButtonReturn ? field.stringValue : nil
    }

    func browseArchive() {
        if let item = selectedArchive {
            archiveRequest = ArchiveRequest(source: item.url, destination: other.current.remote == nil ? other.current.directory : nil)
        }
    }

    func packArchive() {
        guard canPackArchives else { return }
        let sources = selected.map(\.url)
        let destination = other.current.directory
        let suggestion = sources.count == 1 ? sources[0].deletingPathExtension().lastPathComponent : "Archiv"
        let alert = NSAlert()
        alert.messageText = "Vytvořit archiv"
        alert.informativeText = "Cílová složka: \(destination.path)"
        alert.addButton(withTitle: "Zabalit")
        alert.addButton(withTitle: "Zrušit")
        let field = NSTextField(string: suggestion)
        field.frame = NSRect(x: 0, y: 65, width: 420, height: 24)
        field.setAccessibilityLabel("Název archivu")
        let formats = NSPopUpButton(frame: NSRect(x: 118, y: 32, width: 172, height: 26), pullsDown: false)
        formats.addItems(withTitles: ArchiveFormat.writable.map(\.title))
        formats.setAccessibilityLabel("Formát archivu")
        let label = NSTextField(labelWithString: "Formát archivu")
        label.frame = NSRect(x: 0, y: 36, width: 112, height: 18)
        let password = archivePasswordField("Volitelné heslo pro ZIP (AES-256)")
        let controls = NSView(frame: NSRect(x: 0, y: 0, width: 420, height: 89))
        for control in [field, label, formats, password] { controls.addSubview(control) }
        field.nextKeyView = formats
        formats.nextKeyView = password
        alert.accessoryView = controls
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let name = field.stringValue
        let key = password.stringValue.isEmpty ? nil : password.stringValue
        let format = ArchiveFormat.writable[formats.indexOfSelectedItem]
        tab.saveSelection()
        run("Vytvoření \(format.title)") {
            try FileOperations.validateName(name)
            let filename = ArchiveFormat(fileName: name) == format ? name : ArchiveFormat.baseName(of: name) + "." + format.fileExtension
            let target = destination.appendingPathComponent(filename)
            try FileOperations.pack(sources, to: target, format: format, password: key)
            var report = OperationReport(); report.completed = [target]; return report
        }
    }

    func unpackArchive() {
        guard canUnpackArchive, let item = selected.first, let format = ArchiveFormat(fileName: item.name) else { return }
        let destination = other.current.directory
        let suggestion = ArchiveFormat.baseName(of: item.name)
        let alert = NSAlert()
        alert.messageText = "Rozbalit \(format.title)"
        alert.informativeText = "Nová složka v: \(destination.path)"
        alert.addButton(withTitle: "Rozbalit")
        alert.addButton(withTitle: "Zrušit")
        let field = NSTextField(string: suggestion.isEmpty ? "Archiv" : suggestion)
        field.frame = NSRect(x: 0, y: 32, width: 420, height: 24)
        field.setAccessibilityLabel("Název cílové složky")
        let password = archivePasswordField("Heslo archivu (volitelné)")
        let controls = NSView(frame: NSRect(x: 0, y: 0, width: 420, height: 56))
        controls.addSubview(field)
        controls.addSubview(password)
        field.nextKeyView = password
        alert.accessoryView = controls
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let name = field.stringValue
        let key = password.stringValue.isEmpty ? nil : password.stringValue
        let limit = preferences.archiveLimitBytes
        run("Rozbalení \(format.title)") {
            try FileOperations.validateName(name)
            let target = destination.appendingPathComponent(name)
            try FileOperations.unpack(item.url, to: target, password: key, maximumBytes: limit)
            var report = OperationReport(); report.completed = [target]; return report
        }
    }

    private func archivePasswordField(_ label: String) -> NSSecureTextField {
        let field = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 420, height: 24))
        field.placeholderString = label
        field.setAccessibilityLabel(label)
        return field
    }

    func copyPaths() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(selected.map { tab.displayPath($0.url) }.joined(separator: "\n"), forType: .string)
        message = "Cesty zkopírovány"
    }

    var isCurrentFavorite: Bool { preferences.favoritePaths.contains(tab.directory.path) }

    func toggleFavorite(_ directory: URL? = nil) {
        guard directory?.isFileURL ?? (tab.remote == nil) else { return }
        let path = (directory ?? tab.directory).standardizedFileURL.path
        if preferences.favoritePaths.contains(path) { preferences.favoritePaths.removeAll { $0 == path } }
        else { preferences.favoritePaths.append(path) }
    }

    func openFavorite(_ path: String, in folder: FolderTab? = nil) {
        let target = folder ?? tab
        do { target.navigate(try DirectoryReader.directory(at: path, relativeTo: target.directory), showHidden: preferences.showHidden) }
        catch { alertMessage = error.localizedDescription }
    }

    func openSelectedFolder(inNewTab: Bool) {
        guard let item = cursorEntry, item.isDirectory else { return }
        if inNewTab { active.addTab(showHidden: preferences.showHidden, url: item.url); focusRequest += 1 }
        else { openLocation(item.url, from: tab, in: other.current) }
    }

    func cycleTab(_ direction: Int) { active.cycleTab(direction); focusRequest += 1 }

    func closeActiveTab() {
        guard !tab.pinned else { message = "Připnutý tab nejprve odepněte."; return }
        guard active.tabs.count > 1 else { return }
        active.closeTab(tab.id)
        focusRequest += 1
    }

    func chooseEditor() {
        let panel = NSOpenPanel()
        panel.title = "Vyberte aplikaci pro F4"
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            preferences.additionalEditors = Array(Set(preferences.editors + [url.path])).sorted()
            preferences.editorPath = url.path
        }
    }

    func syncOtherPanel() { openLocation(tab.directory, from: tab, in: other.current) }

    /// Shows the folder or archive under the cursor in the other panel, otherwise the current folder.
    func openCursorInOtherPanel() {
        let target = other.current
        guard let item = cursorEntry else { openLocation(tab.directory, from: tab, in: target); return }
        if item.isDirectory { openLocation(item.url, from: tab, in: target) }
        else if item.url.isFileURL, ArchiveFormat(fileName: item.name) != nil { openArchive(item.url, in: target) }
        else {
            openLocation(tab.directory, from: tab, in: target)
            target.pendingCursor = item.url
        }
    }

    func openLocation(_ url: URL, from source: FolderTab, in target: FolderTab) {
        if let remote = source.remote, source !== target {
            target.connect(remote, path: url.path, items: [], showHidden: preferences.showHidden)
            target.refresh(showHidden: preferences.showHidden)
        } else { target.navigate(url, showHidden: preferences.showHidden) }
    }
    func switchPanel() { quickView = false; activeLeft.toggle(); focusRequest += 1 }
    func toggleRecursiveFiles() {
        tab.setRecursiveFiles(!tab.recursiveFiles, showHidden: preferences.showHidden)
        focusRequest += 1
    }
    func setIconView(_ enabled: Bool) {
        tab.iconView = enabled
        tab.setRecursiveFiles(false, showHidden: preferences.showHidden)
        focusRequest += 1
    }
    func swapPanels() { quickView = false; let temporary = left; left = right; right = temporary; activeLeft.toggle() }
}
