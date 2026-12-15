import AppKit
import CommanderCore
import SwiftUI
import UniformTypeIdentifiers

/// A plain AppKit table keeps the dense rows and edge-to-edge selection of a commander.
struct CommanderFileTable: NSViewRepresentable {
    let model: CommanderModel
    let tab: FolderTab
    let isLeft: Bool
    let snapshot: Snapshot

    /// Explicit values make SwiftUI propagate changes into the AppKit view.
    struct Snapshot {
        let listing: FolderTab.Listing
        let selection: Set<URL>
        let namePrefix: String
        let parentSelected: Bool
        let active: Bool
        let format: Format
        let directory: URL
        let sort: SortField
        let ascending: Bool
        let focusRequest: Int
        let showParent: Bool
        let recursiveFiles: Bool
        let hiddenColumns: [String]
        let showOwnerColumn: Bool
        let showGroupColumn: Bool
        let folderSizesRevision: UUID?
        let autoSizeColumns: Bool

        @MainActor init(model: CommanderModel, tab: FolderTab, isLeft: Bool) {
            listing = tab.listing
            selection = tab.selection
            namePrefix = tab.namePrefix
            parentSelected = tab.parentSelected
            active = model.activeLeft == isLeft
            format = Format(exact: model.preferences.exactSizes, iso: model.preferences.isoDates)
            directory = tab.directory
            sort = tab.sort
            ascending = tab.ascending
            focusRequest = model.focusRequest
            recursiveFiles = tab.recursiveFiles
            showParent = model.preferences.showParent && !recursiveFiles
            hiddenColumns = model.preferences.hiddenColumns
            showOwnerColumn = model.preferences.showOwnerColumn
            showGroupColumn = model.preferences.showGroupColumn
            folderSizesRevision = model.preferences.showFolderSizes && tab.remote == nil ? tab.contentsRevision : nil
            autoSizeColumns = model.preferences.autoSizeColumns
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(owner: self) }

    func makeNSView(context: Context) -> NSScrollView {
        let table = FileListTable()
        table.style = .plain
        table.backgroundColor = .white
        table.usesAlternatingRowBackgroundColors = false
        table.gridStyleMask = []
        table.rowHeight = 20
        table.intercellSpacing = NSSize(width: 4, height: 0)
        table.allowsMultipleSelection = true
        table.allowsEmptySelection = true
        table.allowsTypeSelect = false
        table.allowsColumnReordering = false
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.focusRingType = .none
        table.setAccessibilityLabel(isLeft ? "Levý panel – soubory" : "Pravý panel – soubory")
        table.selectionHighlightStyle = .regular
        table.delegate = context.coordinator
        table.dataSource = context.coordinator
        table.target = context.coordinator
        table.doubleAction = #selector(Coordinator.openRow)
        table.onActivate = { context.coordinator.activate() }
        table.onCopy = { context.coordinator.owner.model.copyFiles() }
        table.onPaste = { context.coordinator.owner.model.pasteFiles() }
        table.setDraggingSourceOperationMask(.copy, forLocal: true)
        table.setDraggingSourceOperationMask(.copy, forLocal: false)
        table.setAccessibilityHelp("Přetažení kopíruje soubory do zvýrazněné složky.")

        let definitions: [(String, String, CGFloat, CGFloat)] = [
            ("icon", "", 24, 24), ("name", "Název", 260, 100),
            ("size", "Velikost", 76, 62), ("modified", "Datum", 134, 118),
            ("permissions", "Práva", 48, 42), ("folder", "Složka", 145, 90),
            ("owner", SortField.owner.title, 96, 65), ("group", SortField.group.title, 96, 65),
            ("folderSize", "Velikost složky", 108, 94)
        ]
        for (key, title, width, minimum) in definitions {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(key))
            column.title = title
            column.width = width
            column.minWidth = minimum
            column.isHidden = ["folder", "owner", "group", "folderSize"].contains(key)
            column.resizingMask = key == "name" ? [.autoresizingMask, .userResizingMask] : (key == "icon" ? [] : [.userResizingMask])
            if SortField(rawValue: key) != nil { column.sortDescriptorPrototype = NSSortDescriptor(key: key, ascending: true) }
            column.headerCell.font = .systemFont(ofSize: 12, weight: .medium)
            table.addTableColumn(column)
        }
        let menu = NSMenu()
        menu.delegate = context.coordinator
        table.menu = menu
        let scroll = FileDropScrollView()
        scroll.registerForDraggedTypes([.fileURL])
        scroll.location = { [weak table] point in
            let owner = context.coordinator.owner
            if let table {
                let row = table.row(at: table.convert(point, from: nil))
                if let item = context.coordinator.entry(at: row), item.isDirectory, !item.isSymbolicLink {
                    return (item.url, row)
                }
            }
            return (owner.tab.directory, nil)
        }
        scroll.validateFiles = { urls, destination in
            let owner = context.coordinator.owner
            if owner.tab.remote != nil {
                return owner.model.canReceiveFileDrop(at: destination) && !urls.isEmpty && urls.allSatisfy(\.isFileURL)
            }
            return owner.model.canReceiveFileDrop && (try? FileDropPlan(sources: urls, destination: destination)) != nil
        }
        scroll.receiveFiles = { urls, destination in
            let model = context.coordinator.owner.model
            DispatchQueue.main.async { model.receiveFileDrop(urls, to: destination) }
        }
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        scroll.drawsBackground = true
        scroll.backgroundColor = .white
        context.coordinator.table = table
        context.coordinator.folderSizes.changed = { [weak coordinator = context.coordinator] url in
            coordinator?.reloadFolderSize(url)
        }
        return scroll
    }

    static func dismantleNSView(_ scroll: NSScrollView, coordinator: Coordinator) {
        coordinator.folderSizes.configure(revision: nil)
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        let coordinator = context.coordinator
        coordinator.owner = self
        let listing = snapshot.listing
        let selection = snapshot.selection
        let parentSelected = snapshot.parentSelected
        let active = snapshot.active
        let format = snapshot.format
        let hasParent = snapshot.showParent && snapshot.directory.path != "/"
        let directory = snapshot.directory
        coordinator.updating = true
        defer { coordinator.updating = false }
        guard let table = coordinator.table else { return }
        let sizesChanged = coordinator.folderSizesRevision != snapshot.folderSizesRevision
        coordinator.folderSizesRevision = snapshot.folderSizesRevision
        coordinator.folderSizes.configure(revision: snapshot.folderSizesRevision)
        table.columnAutoresizingStyle = snapshot.autoSizeColumns ? .uniformColumnAutoresizingStyle : .noColumnAutoresizing
        for column in table.tableColumns {
            let key = column.identifier.rawValue
            column.isHidden = switch key {
            case "folder": !snapshot.recursiveFiles
            case "owner": !snapshot.showOwnerColumn
            case "group": !snapshot.showGroupColumn
            case "folderSize": snapshot.folderSizesRevision == nil
            case "name", "icon": false
            default: snapshot.hiddenColumns.contains(key)
            }
        }
        let changedDirectory = coordinator.directory != directory
        let changedMode = coordinator.recursiveFiles != snapshot.recursiveFiles
        if coordinator.listingRevision != listing.revision || coordinator.hasParent != hasParent || coordinator.format != format || changedDirectory || changedMode || sizesChanged {
            coordinator.entries = listing.entries
            coordinator.listingRevision = listing.revision
            coordinator.hasParent = hasParent
            coordinator.format = format
            coordinator.directory = directory
            coordinator.recursiveFiles = snapshot.recursiveFiles
            table.reloadData()
            if (changedDirectory || changedMode) && table.numberOfRows > 0 { table.scrollRowToVisible(0) }
        }
        let offset = hasParent ? 1 : 0
        let selectedIndices = selection.compactMap { listing.indexByURL[$0] }.sorted()
        var rows = IndexSet(selectedIndices.map { $0 + offset })
        if hasParent && parentSelected && selection.isEmpty { rows.insert(0) }
        // Activation can redraw SwiftUI before AppKit finishes a mouse selection.
        if (!table.isHandlingMouse || changedDirectory) && table.selectedRowIndexes != rows {
            table.selectRowIndexes(rows, byExtendingSelection: false)
        }
        if !snapshot.namePrefix.isEmpty, let row = rows.first,
           coordinator.lastPrefix != snapshot.namePrefix || coordinator.lastMatchRow != row {
            table.scrollRowToVisible(row)
        }
        coordinator.lastPrefix = snapshot.namePrefix
        coordinator.lastMatchRow = rows.first
        let descriptor = NSSortDescriptor(key: snapshot.sort.rawValue, ascending: snapshot.ascending)
        if table.sortDescriptors != [descriptor] { table.sortDescriptors = [descriptor] }
        table.enumerateAvailableRowViews { row, _ in row.isEmphasized = active; row.needsDisplay = true }
        let focusRequest = snapshot.focusRequest
        if changedDirectory || coordinator.focusRequest != focusRequest {
            coordinator.focusRequest = focusRequest
            if active {
                DispatchQueue.main.async { [weak table] in
                    guard let table, model.activeLeft == isLeft, model.active.current.id == tab.id else { return }
                    table.window?.makeFirstResponder(table)
                }
            }
        }
    }

    struct Format: Equatable { var exact = false; var iso = false }

    @MainActor final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSMenuDelegate {
        var owner: CommanderFileTable
        weak var table: FileListTable?
        var entries: [FileEntry] = []
        var listingRevision: UUID?
        var directory: URL?
        var hasParent = false
        var recursiveFiles = false
        var format = Format()
        let folderSizes = FolderSizeColumn()
        var folderSizesRevision: UUID?
        var updating = false
        var lastPrefix = ""
        var lastMatchRow: Int?
        var focusRequest = 0

        init(owner: CommanderFileTable) { self.owner = owner; focusRequest = owner.snapshot.focusRequest }
        func activate() { owner.model.activeLeft = owner.isLeft }
        func entry(at row: Int) -> FileEntry? {
            let index = row - (hasParent ? 1 : 0)
            return entries.indices.contains(index) ? entries[index] : nil
        }
        func numberOfRows(in tableView: NSTableView) -> Int { entries.count + (hasParent ? 1 : 0) }

        func reloadFolderSize(_ url: URL) {
            guard let table, let index = owner.snapshot.listing.indexByURL[url] else { return }
            let column = table.column(withIdentifier: NSUserInterfaceItemIdentifier("folderSize"))
            let row = index + (hasParent ? 1 : 0)
            guard column >= 0, table.view(atColumn: column, row: row, makeIfNecessary: false) != nil else { return }
            table.reloadData(forRowIndexes: IndexSet(integer: row), columnIndexes: IndexSet(integer: column))
        }

        func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
            guard let column else { return nil }
            let item = entry(at: row)
            if column.identifier.rawValue == "icon" {
                let view = tableView.makeView(withIdentifier: column.identifier, owner: nil) as? NSImageView ?? NSImageView()
                view.identifier = column.identifier
                view.imageScaling = .scaleProportionallyDown
                if let item {
                    if item.availability != .local {
                        view.image = NSImage(systemSymbolName: "icloud.and.arrow.down", accessibilityDescription: item.availability.rawValue)
                    } else { view.image = item.isDirectory ? FileIcons.folder : FileIcons.image(for: item) }
                    view.contentTintColor = item.isDirectory ? NSColor(red: 0.83, green: 0.58, blue: 0.13, alpha: 1) : nil
                } else {
                    view.image = NSImage(systemSymbolName: "arrow.up.circle.fill", accessibilityDescription: "Nadřazená složka")
                    view.contentTintColor = NSColor(red: 0.34, green: 0.61, blue: 0.23, alpha: 1)
                }
                return view
            }
            let cell = tableView.makeView(withIdentifier: column.identifier, owner: nil) as? FileListCell ?? FileListCell()
            cell.identifier = column.identifier
            let text = cell.label
            text.stringValue = ""
            text.alignment = .natural
            text.setAccessibilityLabel(nil)
            switch column.identifier.rawValue {
            case "name":
                text.stringValue = item?.name ?? ".."
                text.setAccessibilityLabel(item?.name ?? "Nadřazená složka")
            case "size":
                text.stringValue = item.map { $0.isDirectory ? "<DIR>" : DisplayFormat.size($0.size, exact: format.exact) } ?? "<DIR>"
                text.alignment = .right
            case "modified": text.stringValue = item.map { DisplayFormat.date($0.modified, iso: format.iso) } ?? ""
            case "permissions": text.stringValue = item?.ownerPermissions ?? ""
            case "owner": text.stringValue = item.map { $0.owner ?? "—" } ?? ""
            case "group": text.stringValue = item.map { $0.group ?? "—" } ?? ""
            case "folderSize":
                if let item, item.isDirectory, !item.isSymbolicLink {
                    if let result = folderSizes.value(for: item.url) {
                        let size = DisplayFormat.size(result.logicalBytes, exact: format.exact)
                        text.stringValue = result.incomplete ? "≥ " + size : size
                        if result.incomplete { text.setAccessibilityLabel("Neúplný součet, nejméně " + size) }
                    } else { text.stringValue = "…"; text.setAccessibilityLabel("Počítám velikost složky") }
                    text.alignment = .right
                }
            case "folder":
                if let item, let directory {
                    let parent = item.url.deletingLastPathComponent().path
                    let prefix = directory.path == "/" ? "/" : directory.path + "/"
                    text.stringValue = parent == directory.path ? "." :
                        (parent.hasPrefix(prefix) ? String(parent.dropFirst(prefix.count)) : parent)
                }
            default: break
            }
            cell.baseColor = item?.name.hasPrefix(".") == true ? .secondaryLabelColor : .labelColor
            text.textColor = cell.baseColor
            cell.toolTip = item.map { $0.availability == .local ? $0.url.path : "\($0.url.path) · \($0.availability.rawValue)" } ?? "Nadřazená složka"
            return cell
        }

        func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
            let view = FileListRow()
            view.isEmphasized = owner.model.activeLeft == owner.isLeft
            return view
        }

        func tableViewSelectionDidChange(_ notification: Notification) {
            guard !updating, let table else { return }
            activate()
            owner.tab.endNameSearch()
            let urls = Set(table.selectedRowIndexes.compactMap { entry(at: $0)?.url })
            owner.tab.selection = urls
            owner.tab.cursorURL = entry(at: table.selectedRow)?.url
            owner.tab.parentSelected = hasParent && table.selectedRowIndexes.contains(0) && urls.isEmpty
        }

        func tableView(_ tableView: NSTableView, sortDescriptorsDidChange oldDescriptors: [NSSortDescriptor]) {
            guard !updating, let descriptor = tableView.sortDescriptors.first,
                  let key = descriptor.key, let field = SortField(rawValue: key) else { return }
            activate()
            owner.tab.endNameSearch()
            owner.tab.sort = field
            owner.tab.ascending = descriptor.ascending
        }

        @objc func openRow() {
            guard let table, table.clickedRow >= 0 else { return }
            activate()
            if let item = entry(at: table.clickedRow) { owner.model.open(item, in: owner.tab) }
            else { owner.tab.navigate(owner.tab.parentDirectory, showHidden: owner.model.preferences.showHidden) }
        }

        func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
            guard owner.model.canAddTransfer, let item = entry(at: row), item.url.isFileURL else { return nil }
            owner.model.message = "Přetahuji: \(item.name)"
            return item.url as NSURL
        }

        func tableView(_ tableView: NSTableView, draggingSession session: NSDraggingSession, willBeginAt screenPoint: NSPoint, forRowIndexes rowIndexes: IndexSet) {
            activate()
            owner.tab.selection = Set(rowIndexes.compactMap { entry(at: $0)?.url })
            owner.tab.parentSelected = false
        }

        func tableView(_ tableView: NSTableView, draggingSession session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
            if operation.isEmpty && owner.model.message.hasPrefix("Přetahuji:") {
                owner.model.message = "Přetažení zrušeno"
            }
        }

        func menuNeedsUpdate(_ menu: NSMenu) {
            menu.removeAllItems()
            let model = owner.model
            func add(_ title: String, _ key: String, enabled: Bool = true) {
                let item = NSMenuItem(title: title, action: #selector(menuAction(_:)), keyEquivalent: "")
                item.target = self; item.representedObject = key; item.isEnabled = enabled
                menu.addItem(item)
            }
            menu.autoenablesItems = false
            if !owner.tab.selection.isEmpty {
                add("Otevřít", "open")
                if model.selected.count == 1, model.selected.first?.isDirectory == true {
                    add("Otevřít v novém tabu", "newTab")
                    add("Otevřít ve druhém panelu", "otherPanel")
                }
                add("Spočítat velikost…", "size", enabled: !model.busy && owner.tab.remote == nil)
                add("Kontrolní součty…", "checksum", enabled: model.canCalculateChecksum)
                add(model.preferences.menuLabel("Náhled", for: .preview), "preview")
                add(model.preferences.menuLabel("Upravit", for: .edit), "edit")
                menu.addItem(.separator())
                add(model.preferences.menuLabel("Kopírovat…", for: .copy), "copy", enabled: model.canTransferSelection)
                add(model.preferences.menuLabel("Přesunout…", for: .move), "move", enabled: model.canTransferSelection)
                add(model.preferences.menuLabel("Přejmenovat…", for: .rename), "rename", enabled: !model.busy && model.selected.count == 1)
                add("Hromadně přejmenovat…", "batchRename", enabled: !model.busy && owner.tab.remote == nil)
                add(owner.tab.remote == nil ? model.preferences.menuLabel("Do Koše…", for: .trash) : model.preferences.menuLabel("Smazat ze serveru…", for: .trash), "trash", enabled: !model.busy)
                menu.addItem(.separator())
                add("Kopírovat cesty", "paths")
                add("Ukázat ve Finderu", "finder", enabled: owner.tab.remote == nil)
                menu.addItem(.separator())
            }
            add(model.preferences.menuLabel("Nová složka…", for: .folder), "folder", enabled: !model.busy)
            add("Nový soubor…", "file", enabled: !model.busy)
            add("Vybrat vše", "all")
            add("Invertovat výběr", "invert")
        }

        @objc func menuAction(_ sender: NSMenuItem) {
            activate()
            let model = owner.model
            switch sender.representedObject as? String {
            case "open": model.openSelected()
            case "newTab": model.openSelectedFolder(inNewTab: true)
            case "otherPanel": model.openSelectedFolder(inNewTab: false)
            case "size": model.calculateSize()
            case "checksum": model.calculateChecksum()
            case "preview": model.preview()
            case "edit": model.edit()
            case "copy": model.transfer(.copy)
            case "move": model.transfer(.move)
            case "rename": model.rename()
            case "batchRename": model.showBatchRename()
            case "trash": model.trash()
            case "paths": model.copyPaths()
            case "finder": NSWorkspace.shared.activateFileViewerSelecting(model.selected.map(\.url))
            case "folder": model.newItem(directory: true)
            case "file": model.newItem(directory: false)
            case "all": owner.tab.selection = Set(entries.map(\.url)); owner.tab.parentSelected = false
            case "invert": owner.tab.selection = Set(entries.map(\.url)).subtracting(owner.tab.selection); owner.tab.parentSelected = false
            default: break
            }
        }
    }
}

/// Register the scroll view so the empty area below the final row is a drop target too.
final class FileDropScrollView: NSScrollView {
    var location: ((NSPoint) -> (URL, Int?))?
    var validateFiles: (([URL], URL) -> Bool)?
    var receiveFiles: (([URL], URL) -> Void)?
    private var highlighted = false {
        didSet {
            wantsLayer = true
            layer?.borderColor = NSColor.controlAccentColor.cgColor
            layer?.borderWidth = highlighted ? 3 : 0
        }
    }
    private func urls(_ sender: NSDraggingInfo) -> [URL] {
        (sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
    }
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { draggingUpdated(sender) }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        let target = validTarget(sender, files: urls(sender))
        showTarget(target)
        return target == nil ? [] : .copy
    }
    override func draggingExited(_ sender: NSDraggingInfo?) { showTarget(nil) }
    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        validTarget(sender, files: urls(sender)) != nil
    }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        showTarget(nil)
        let files = urls(sender)
        guard let (url, _) = validTarget(sender, files: files), let receiveFiles else { return false }
        receiveFiles(files, url)
        return true
    }
    override func concludeDragOperation(_ sender: NSDraggingInfo?) { showTarget(nil) }

    private func validTarget(_ sender: NSDraggingInfo, files: [URL]) -> (URL, Int?)? {
        guard sender.draggingSourceOperationMask.contains(.copy), let target = location?(sender.draggingLocation),
              validateFiles?(files, target.0) == true else { return nil }
        return target
    }

    private func showTarget(_ target: (URL, Int?)?) {
        highlighted = target != nil && target?.1 == nil
        if let table = documentView as? NSTableView {
            table.setDropRow(target?.1 ?? -1, dropOperation: .on)
        }
    }
}

final class FileListTable: NSTableView {
    var onActivate: (() -> Void)?
    var onCopy: (() -> Void)?
    var onPaste: (() -> Void)?
    @objc func copy(_ sender: Any?) { onCopy?() }
    @objc func paste(_ sender: Any?) { onPaste?() }
    var isHandlingMouse = false
    override func becomeFirstResponder() -> Bool { onActivate?(); return super.becomeFirstResponder() }
    override func mouseDown(with event: NSEvent) {
        isHandlingMouse = true
        defer { isHandlingMouse = false }
        onActivate?()
        super.mouseDown(with: event)
    }
    override func rightMouseDown(with event: NSEvent) {
        isHandlingMouse = true
        defer { isHandlingMouse = false }
        onActivate?()
        let row = self.row(at: convert(event.locationInWindow, from: nil))
        if row >= 0 && !isRowSelected(row) { selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false) }
        super.rightMouseDown(with: event)
    }
}

private final class FileListRow: NSTableRowView {
    override func drawSelection(in dirtyRect: NSRect) {
        guard isSelected else { return }
        (isEmphasized ? NSColor(red: 0.05, green: 0.28, blue: 0.86, alpha: 1) : NSColor(white: 0.83, alpha: 1)).setFill()
        bounds.fill()
    }
}

private final class FileListCell: NSTableCellView {
    let label = NSTextField(labelWithString: "")
    var baseColor: NSColor = .labelColor

    init() {
        super.init(frame: .zero)
        label.font = .systemFont(ofSize: 13)
        label.lineBreakMode = .byTruncatingMiddle
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        textField = label
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -2),
            label.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("FileListCell is created programmatically") }

    override var backgroundStyle: NSView.BackgroundStyle {
        didSet { textField?.textColor = backgroundStyle == .emphasized ? .white : baseColor }
    }
}
