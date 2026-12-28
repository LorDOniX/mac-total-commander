import AppKit
import CommanderCore
import Quartz
import SwiftUI

struct CommanderView: View {
    @Bindable var model: CommanderModel
    @Environment(\.openWindow) private var openWindow
    @State private var keyMonitor: Any?

    var body: some View {
        VStack(spacing: 0) {
            if model.preferences.showToolbar { header }
            HSplitView {
                if !model.singlePanel || model.activeLeft || model.quickView { side(model.left, isLeft: true) }
                if !model.singlePanel || !model.activeLeft || model.quickView { side(model.right, isLeft: false) }
            }
            .padding(.horizontal, 4)
            if model.preferences.showCommandLine { CommandLineView(model: model) }
            if model.terminalVisible, let terminal = model.terminal {
                Divider()
                CommanderTerminalPane(model: model, terminal: terminal).frame(height: 225)
            }
            if let progress = model.transferProgress { TransferView(model: model, progress: progress) }
            if !model.transferQueue.isEmpty || !model.transferHistory.isEmpty || model.transferQueuePaused ||
                model.transferQueueStorageIssue != nil || model.transferRecovery != nil {
                TransferQueueView(model: model)
            }
            if model.preferences.showStatusBar { statusBar }
            if model.preferences.showCommandBar { actionBar }
        }
        .background(CommanderStyle.chrome)
        .preferredColorScheme(.light)
        .navigationTitle(model.tab.location.display)
        .background(MainWindowReader(model: model))
        .onAppear {
            model.refreshAll()
            model.observeFolders()
            keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                if handleKey(event) { return nil }
                refreshMenuState(for: event)
                return event
            }
        }
        .onDisappear {
            model.stopObservingFolders()
            if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
            keyMonitor = nil
        }
        .onChange(of: model.session) { _, _ in model.saveSession() }
        .onChange(of: model.transferManagerRequest) { _, _ in openWindow.showQueue(for: model) }
        .onChange(of: model.alertMessage) { _, value in if value == nil { model.runNextTransfer() } }
        .onChange(of: model.observedDirectories) { _, _ in model.observeFolders() }
        .onChange(of: model.observedRecursiveDirectories) { _, _ in model.observeFolders() }
        .onChange(of: model.visibleFolderIDs) { _, _ in
            model.observeFolders()
            for folder in model.visibleFolders { folder.refresh(showHidden: model.preferences.showHidden) }
        }
        .onChange(of: model.preferences.showHidden) { _, _ in model.refreshAll() }
        .onChange(of: model.preferences.foldersFirst) { _, _ in model.refreshAll() }
        .onChange(of: model.preferences.showParent) { _, _ in model.refreshAll() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            if !model.busy { model.refreshAll() }
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didMountNotification)) { _ in
            model.observeFolders()
            if !model.busy { model.refreshAll() }
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didUnmountNotification)) { _ in
            model.observeFolders()
            if !model.busy { model.refreshAll() }
        }
        .alert("Mac Commander", isPresented: Binding(get: { model.alertMessage != nil }, set: { if !$0 { model.alertMessage = nil } })) {
            Button("OK") { model.alertMessage = nil }
        } message: { Text(model.alertMessage ?? "") }
        .sheet(isPresented: Binding(get: { model.previewURL != nil }, set: { if !$0 { model.previewURL = nil } })) {
            if let url = model.previewURL { PreviewSheet(url: url) }
        }
        .sheet(isPresented: $model.showSearch) {
            SearchView(root: model.tab.directory) { url in
                model.tab.navigate(url.deletingLastPathComponent(), showHidden: model.preferences.showHidden, cursor: url)
                model.showSearch = false
            }
        }
        .sheet(isPresented: $model.showBookmarks) { BookmarksEditor(model: model) }
        .sheet(item: $model.sizeRequest) { request in FolderSizeView(roots: request.roots) }
        .sheet(item: $model.checksumRequest) { request in ChecksumView(urls: request.urls) }
        .sheet(item: $model.archiveRequest) { request in ArchiveBrowserView(model: model, request: request) }
        .sheet(item: $model.filePartsRequest) { request in FilePartsView(model: model, request: request) }
        .sheet(item: $model.fileMetadataRequest) { request in FileMetadataView(model: model, request: request) }
        .sheet(item: $model.filePropertiesRequest) { request in FilePropertiesView(request: request) }
        .sheet(isPresented: $model.showOperationHistory) { OperationLogView(entries: model.operationHistory) }
        .sheet(isPresented: $model.showUserCommands) {
            UserCommandsView(model: model, directory: model.tab.directory, files: model.selected.map(\.url))
        }
        .sheet(item: $model.manifestRequest) { request in ManifestView(url: request.url) }
        .sheet(item: $model.comparisonRequest) { request in FolderComparisonView(model: model, request: request) }
        .sheet(isPresented: $model.showFolderSync) {
            FolderSyncView(model: model, left: model.left.current.directory, right: model.right.current.directory)
        }
        .sheet(item: $model.mergeRequest) { request in FolderMergeView(model: model, request: request) }
        .sheet(isPresented: $model.showCommandBarEditor) { CommandBarEditor(preferences: model.preferences) }
        .sheet(item: $model.batchRenameRequest) { request in BatchRenameView(model: model, request: request) }
        .sheet(isPresented: $model.showServers) { ServerConnectionsView(model: model, target: model.tab) }
        .sheet(item: $model.sourceManager) { manager in
            switch manager {
            case .smb: SMBConnectionsView(model: model, target: model.tab)
            case .bonjour: BonjourSourcesView(model: model, target: model.tab)
            case .android: AndroidDevicesView(model: model, target: model.tab)
            case .cloud: CloudSourcesView(model: model, target: model.tab)
            case .provider: ProviderConnectView(model: model, target: model.tab)
            }
        }
        .sheet(isPresented: $model.showRemoteEdits) { RemoteEditsView(model: model) }
    }

    private var header: some View {
        HStack(spacing: 10) {
            CommanderToolGroup {
                tool("rectangle.badge.plus", "Nový tab · ⌘T") { model.active.addTab(showHidden: model.preferences.showHidden) }
                tool("externaldrive", "Stejná cesta ve druhém panelu · ⌘=", color: .gray) { model.syncOtherPanel() }
            }
            CommanderToolGroup {
                tool("arrow.left.circle.fill", "Zpět", color: CommanderStyle.green, disabled: model.tab.back.isEmpty) { model.tab.goBack(showHidden: model.preferences.showHidden) }
                tool("arrow.right.circle.fill", "Vpřed", color: CommanderStyle.green, disabled: model.tab.forward.isEmpty) { model.tab.goForward(showHidden: model.preferences.showHidden) }
            }
            CommanderToolGroup {
                tool("arrow.up.circle.fill", "O úroveň výše · Backspace", color: CommanderStyle.green, disabled: !model.tab.hasParentDirectory) { model.tab.navigate(model.tab.parentDirectory, showHidden: model.preferences.showHidden) }
                tool("house.fill", "Domovská složka", color: CommanderStyle.folder) { model.tab.navigate(FileManager.default.homeDirectoryForCurrentUser, showHidden: model.preferences.showHidden) }
            }
            CommanderToolGroup {
                Menu { FavoritesMenuContents(model: model) } label: {
                    Image(systemName: model.isCurrentFavorite ? "star.fill" : "star")
                        .font(.system(size: 17)).foregroundStyle(CommanderStyle.folder).frame(width: 31, height: 25)
                }.menuStyle(.borderlessButton).fixedSize().help("Oblíbené složky · ⌘D přidat/odebrat").accessibilityLabel("Oblíbené složky")
            }
            CommanderToolGroup {
                tool("folder.badge.plus", model.preferences.menuLabel("Nová složka", for: .folder), color: CommanderStyle.folder, disabled: model.busy) { model.newItem(directory: true) }
                tool("doc.badge.plus", "Nový soubor · ⌘N", disabled: model.busy) { model.newItem(directory: false) }
            }
            CommanderToolGroup {
                tool("arrow.clockwise", model.preferences.menuLabel("Obnovit", for: .refresh), color: CommanderStyle.green) { model.refreshAll() }
                tool("arrow.left.arrow.right", "Prohodit panely · ⌘U", color: CommanderStyle.green) { model.swapPanels() }
            }
            CommanderToolGroup {
                tool("shippingbox", "Zabalit do archivu v druhém panelu", color: CommanderStyle.folder, disabled: !model.canPackArchives) { model.packArchive() }
                tool("shippingbox.and.arrow.backward", "Rozbalit archiv do druhého panelu", color: CommanderStyle.folder, disabled: !model.canUnpackArchive) { model.unpackArchive() }
            }
            CommanderToolGroup {
                tool("binoculars.fill", "Hledat v podsložkách · ⌘⇧F", color: .gray, disabled: model.tab.remote != nil) { model.showSearch = true }
                tool("line.3.horizontal.decrease", "Filtrovat aktuální složku · ⌘F", color: .gray) { model.tab.filterVisible.toggle() }
                CommanderToolButton(icon: "list.bullet.indent", help: "Soubory včetně podsložek · ⌘⌥B",
                                    selected: model.tab.recursiveFiles, disabled: model.tab.remote != nil) { model.toggleRecursiveFiles() }
            }
            CommanderToolGroup {
                CommanderToolButton(icon: "eye", help: "Skryté soubory · ⌘⇧.", color: CommanderStyle.green, selected: model.preferences.showHidden) { model.preferences.showHidden.toggle() }
                CommanderToolButton(icon: "list.bullet", help: "Seznam", selected: !model.tab.iconView && !model.tab.recursiveFiles) { model.setIconView(false) }
                CommanderToolButton(icon: "square.grid.2x2", help: "Ikony", selected: model.tab.iconView && !model.tab.recursiveFiles) { model.setIconView(true) }
                CommanderToolButton(icon: "sidebar.left", help: "Strom složek · ⌘J", selected: model.tab.folderTreeVisible) { model.tab.folderTreeVisible.toggle() }
            }
            CommanderToolGroup {
                tool("pencil", model.preferences.menuLabel("Přejmenovat", for: .rename), color: CommanderStyle.folder, disabled: model.busy || model.cursorEntry == nil) { model.rename() }
                tool("list.number", "Hromadně přejmenovat · ⌥F6", color: CommanderStyle.folder,
                     disabled: model.busy || model.tab.remote != nil || model.selected.isEmpty) { model.showBatchRename() }
                tool("doc.on.clipboard", "Kopírovat vybrané cesty · ⌘⇧C", disabled: model.selected.isEmpty) { model.copyPaths() }
            }
            CommanderToolGroup {
                CommanderToolButton(icon: "terminal", help: "Místní terminál · ⌘⌥T",
                                    selected: model.terminalVisible, disabled: !model.canToggleTerminal) { model.toggleTerminal() }
                tool("network", "Připojení k serveru · ⌘K", disabled: model.busy) { model.showServers = true }
                if !model.remoteEdits.isEmpty {
                    tool("square.and.arrow.up", "Úpravy souborů na serveru") { model.showRemoteEdits = true }
                }
            }
            CommanderToolGroup {
                SettingsLink { Image(systemName: "gearshape.fill").font(.system(size: 17)).foregroundStyle(.gray).frame(width: 31, height: 25) }
                    .buttonStyle(.plain).help("Nastavení").accessibilityLabel("Nastavení")
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10).frame(height: 36)
    }

    private func tool(_ icon: String, _ help: String, color: Color = CommanderStyle.blue, disabled: Bool = false, action: @escaping () -> Void) -> some View {
        CommanderToolButton(icon: icon, help: help, color: color, disabled: disabled, action: action)
    }

    private var statusBar: some View {
        HStack(spacing: 8) {
            if model.busy { ProgressView().controlSize(.small) }
            Text(model.cursorEntry?.name ?? "..").lineLimit(1).fontWeight(.medium)
            if model.busy || model.message != "Připraveno" {
                Text("· \(model.message)").foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            if model.tab.remote == nil, let values = try? model.tab.directory.resourceValues(forKeys: [.volumeAvailableCapacityKey, .volumeTotalCapacityKey]),
               let free = values.volumeAvailableCapacity, let total = values.volumeTotalCapacity {
                Text("Volno: \(DisplayFormat.size(Int64(free), exact: false)) / \(DisplayFormat.size(Int64(total), exact: false))")
                    .monospacedDigit().padding(.horizontal, 5).frame(height: 23)
                    .background(alignment: .leading) {
                        GeometryReader { proxy in
                            Color(red: 0.98, green: 0.76, blue: 0.23).frame(width: proxy.size.width * CGFloat(free) / CGFloat(max(total, 1)))
                        }
                    }
                    .background(Color(white: 0.88)).overlay(Rectangle().strokeBorder(CommanderStyle.border))
            }
        }.font(.system(size: 12)).padding(.horizontal, 5).frame(height: 30)
    }

    private var actionBar: some View {
        HStack(spacing: 7) {
            ForEach(model.preferences.barCommands) { command in
                let title = command == .trash && model.tab.remote != nil ? "Smazat" : command.title
                let key = model.preferences.keyLabel(for: command)
                action(title + (key.map { " [\($0)]" } ?? ""), command.icon, destructive: command == .trash,
                       enabled: command.enabled(in: model)) { command.perform(in: model) }
            }
        }
        .padding(.horizontal, 8).padding(.bottom, 7)
    }

    private func action(_ title: String, _ icon: String, destructive: Bool, enabled: Bool, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            HStack(spacing: 7) {
                Image(systemName: icon).foregroundStyle(destructive ? Color.red.opacity(0.7) : CommanderStyle.blue)
                Text(title).font(.system(size: 12, weight: .medium)).lineLimit(1).minimumScaleFactor(0.85)
            }.opacity(enabled ? 1 : 0.4)
        }.buttonStyle(CommanderActionStyle()).disabled(!enabled)
    }

    /// The container stays the same for the panel and the quick view, so the split keeps its widths.
    private func side(_ pane: PaneState, isLeft: Bool) -> some View {
        ZStack {
            if model.quickView && model.activeLeft != isLeft { QuickViewPane(model: model) }
            else { FilePane(model: model, pane: pane, isLeft: isLeft) }
        }
        .frame(minWidth: 460, maxHeight: .infinity)
    }

    /// SwiftUI updates disabled items only when a menu opens, a shortcut would meet the old state.
    private func refreshMenuState(for event: NSEvent) {
        guard !event.modifierFlags.isDisjoint(with: [.command, .option, .control]) || event.keyCode == 36 else { return }
        for item in NSApp.mainMenu?.items ?? [] {
            if let menu = item.submenu { menu.delegate?.menuNeedsUpdate?(menu) }
        }
    }

    private func handleKey(_ event: NSEvent) -> Bool {
        // The menu is disabled while a modal dialog runs.
        if let dialog = NSApp.modalWindow, event.window === dialog { return model.handleTextShortcut(event) }
        guard let owner = model.mainWindow, let window = event.window,
              window === owner || window.sheetParent === owner || window === model.queueWindow else { return false }
        if NSApp.modalWindow == nil, event.window?.sheets.isEmpty == true,
           let handled = model.terminal?.route(event) { return handled }
        if model.handleTextShortcut(event) { return true }
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if flags == .command || flags == [.command, .option], let conflict = model.transferConflict,
           let window = event.window, window.sheets.isEmpty, NSApp.modalWindow == nil,
           window === model.mainWindow || window === model.queueWindow {
            if flags == .command {
                let decision: TransferConflictDecision? = switch event.keyCode {
                case 18: .skip
                case 19: .keepBoth
                case 20: conflict.canReplace ? .replace : nil
                default: nil
                }
                if let decision { model.resolveTransferConflict(conflict, decision: decision); return true }
            } else {
                let answer: ConflictAnswer? = switch event.keyCode {
                case 18: .skip
                case 20: conflict.canReplace ? .replace : nil
                case 21: conflict.canReplace ? .replaceOlder : nil
                default: nil
                }
                if let answer { model.resolveTransferConflict(conflict, forAll: answer); return true }
            }
        }
        if model.commandLineFocused, event.window === model.mainWindow, NSApp.modalWindow == nil {
            if insertIntoCommandLine(event.keyCode, flags: flags) { return true }
            if flags.isEmpty, event.keyCode == 126 || event.keyCode == 125 {
                model.browseCommandHistory(event.keyCode == 126 ? -1 : 1)
                return true
            }
        }
        guard model.mainWindow != nil, event.window === model.mainWindow,
              NSApp.keyWindow?.sheets.isEmpty != false, !model.showSearch, model.previewURL == nil,
              NSApp.modalWindow == nil,
              !(NSApp.keyWindow?.firstResponder is NSTextView) else { return false }
        // Let standard focus navigation and button activation reach the transfer controls.
        if (model.transferConflict != nil || model.transferRecovery != nil),
           [48, 36, 76, 49].contains(event.keyCode) { return false }
        let tab = model.tab
        if window.firstResponder is FileListTable || tab.gridFocused {
            if tab.handleNameSearch(event) { return true }
        }
        // The number pad slash, or a typed one on keyboards without it.
        if flags.subtracting(.shift).isEmpty, event.characters == "/" { tab.restoreSelection(); return true }
        if insertIntoCommandLine(event.keyCode, flags: flags) || performCommanderShortcut(event.keyCode, flags: flags) { return true }
        guard flags.isEmpty else { return false }
        if let key = FileCommand.functionKey(for: event.keyCode),
           let command = FileCommand.allCases.first(where: { model.preferences.functionKey(for: $0) == key }) {
            command.perform(in: model)
            return true
        }
        if model.busy && ![48, 36, 76, 51, 49, 114].contains(event.keyCode) { return false }
        switch event.keyCode {
        case 48: model.switchPanel()
        case 36, 76:
            if model.tab.parentSelected && model.preferences.showParent { model.tab.navigate(model.tab.parentDirectory, showHidden: model.preferences.showHidden) }
            else if !model.busy || model.hasSelectedFolder { model.openSelected() }
        case 51: model.tab.navigate(model.tab.parentDirectory, showHidden: model.preferences.showHidden)
        case 49: model.toggleMark()
        case 114: model.tab.markAndAdvance()
        default: return false
        }
        return true
    }

    private func insertIntoCommandLine(_ keyCode: UInt16, flags: NSEvent.ModifierFlags) -> Bool {
        switch (flags, keyCode) {
        case (.control, 36), (.control, 76): model.insertIntoCommandLine(.name)
        case ([.control, .shift], 36), ([.control, .shift], 76): model.insertIntoCommandLine(.path)
        case (.control, 35): model.insertIntoCommandLine(.folder)
        default: return false
        }
        return true
    }

    /// Fixed combinations from Total Commander for Windows.
    private func performCommanderShortcut(_ keyCode: UInt16, flags: NSEvent.ModifierFlags) -> Bool {
        switch (flags, keyCode) {
        case (.shift, 97): FileCommand.rename.perform(in: model)
        case (.shift, 96): model.transfer(.copy, inSameFolder: true)
        case (.shift, 100): model.deletePermanently()
        case (.shift, 118): model.newTextFile()
        case (.command, 123), (.command, 124): model.openCursorInOtherPanel()
        case (.option, 122): model.showDriveMenu(left: true)
        case (.option, 120): model.showDriveMenu(left: false)
        case (.option, 96): model.packArchive()
        case (.option, 98): if model.tab.remote == nil { model.showSearch = true }
        case (.option, 101): model.unpackArchive()
        case (.control, 116): if model.tab.hasParentDirectory { model.goParent(.current) }
        case (.control, 121):
            let isArchive = model.cursorEntry.map { ArchiveFormat(fileName: $0.name) != nil } ?? false
            if model.tab.parentSelected || model.hasSelectedFolder || isArchive { model.openFromMenu() }
        default: return false
        }
        return true
    }
}

struct MainWindowReader: NSViewRepresentable {
    let model: CommanderModel
    var queue = false
    func makeNSView(context: Context) -> WindowProbe {
        let view = WindowProbe()
        // representedURL makes AppKit synchronously inspect the folder for its title icon.
        // Keep the title textual so an unavailable location cannot block window creation.
        view.onAttach = { if queue { model.queueWindow = $0 } else { model.mainWindow = $0 } }
        return view
    }
    func updateNSView(_ view: WindowProbe, context: Context) {}
}

final class WindowProbe: NSView {
    var onAttach: ((NSWindow?) -> Void)?
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); onAttach?(window) }
}

struct PreviewSheet: View {
    let url: URL
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(url.lastPathComponent).font(.headline)
                Spacer()
                Button("Otevřít") { NSWorkspace.shared.open(url) }
                Button("Zavřít") { dismiss() }.keyboardShortcut(.cancelAction)
            }.padding()
            Divider()
            QuickLookPreview(url: url)
        }.frame(width: 850, height: 640)
    }
}

struct QuickLookPreview: NSViewRepresentable {
    let url: URL
    var autostarts = true
    func makeNSView(context: Context) -> QLPreviewView {
        let view = QLPreviewView(frame: .zero, style: .normal)!
        view.autostarts = autostarts
        view.previewItem = url as NSURL
        return view
    }
    func updateNSView(_ view: QLPreviewView, context: Context) {
        if view.previewItem?.previewItemURL != url { view.previewItem = url as NSURL }
    }
}
