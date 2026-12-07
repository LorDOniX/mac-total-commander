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
        let autoSizeColumns: Bool

        @MainActor init(model: CommanderModel, tab: FolderTab, isLeft: Bool) {
            listing = tab.listing
            selection = tab.selection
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
        table.setAccessibilityHelp("Přetažení kopíruje soubory do otevřené složky panelu. Pro přesun použijte F6.")

        let definitions: [(String, String, CGFloat, CGFloat)] = [
            ("icon", "", 24, 24), ("name", "Název", 260, 100),
            ("size", "Velikost", 76, 62), ("modified", "Datum", 134, 118),
            ("permissions", "Práva", 48, 42), ("folder", "Složka", 145, 90)
        ]
        for (key, title, width, minimum) in definitions {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(key))
            column.title = title
            column.width = width
            column.minWidth = minimum
            column.isHidden = key == "folder"
            column.resizingMask = key == "name" ? [.autoresizingMask, .userResizingMask] : (key == "icon" ? [] : [.userResizingMask])
            if ["name", "size", "modified", "permissions"].contains(key) { column.sortDescriptorPrototype = NSSortDescriptor(key: key, ascending: true) }
            column.headerCell.font = .systemFont(ofSize: 12, weight: .medium)
            table.addTableColumn(column)
        }
        let menu = NSMenu()
        menu.delegate = context.coordinator
        table.menu = menu
        let scroll = FileDropScrollView()
        scroll.registerForDraggedTypes([.fileURL])
        scroll.validateFiles = { urls in
            let owner = context.coordinator.owner
            if owner.tab.remote != nil {
                return !owner.model.busy && owner.model.canReceiveFileDrop && !urls.isEmpty && urls.allSatisfy(\.isFileURL)
            }
            return owner.model.canReceiveFileDrop && (try? FileDropPlan(sources: urls, destination: owner.tab.directory)) != nil
        }
        scroll.receiveFiles = { urls in
            let owner = context.coordinator.owner
            let destination = owner.tab.directory
            DispatchQueue.main.async { owner.model.receiveFileDrop(urls, to: destination) }
        }
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        scroll.drawsBackground = true
        scroll.backgroundColor = .white
        context.coordinator.table = table
        return scroll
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
        table.columnAutoresizingStyle = snapshot.autoSizeColumns ? .uniformColumnAutoresizingStyle : .noColumnAutoresizing
        for column in table.tableColumns {
            let key = column.identifier.rawValue
            column.isHidden = key == "folder" ? !snapshot.recursiveFiles :
                snapshot.hiddenColumns.contains(key) && key != "name" && key != "icon"
        }
        let changedDirectory = coordinator.directory != directory
        let changedMode = coordinator.recursiveFiles != snapshot.recursiveFiles
        if coordinator.listingRevision != listing.revision || coordinator.hasParent != hasParent || coordinator.format != format || changedDirectory || changedMode {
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
        var updating = false
        var focusRequest = 0

        init(owner: CommanderFileTable) { self.owner = owner; focusRequest = owner.snapshot.focusRequest }
        func activate() { owner.model.activeLeft = owner.isLeft }
        func entry(at row: Int) -> FileEntry? {
            let index = row - (hasParent ? 1 : 0)
            return entries.indices.contains(index) ? entries[index] : nil
        }
        func numberOfRows(in tableView: NSTableView) -> Int { entries.count + (hasParent ? 1 : 0) }

        func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
            guard let column else { return nil }
            let item = entry(at: row)
            if column.identifier.rawValue == "icon" {
                let view = NSImageView()
                view.imageScaling = .scaleProportionallyDown
                if let item {
                    view.image = item.isDirectory ? NSImage(systemSymbolName: "folder.fill", accessibilityDescription: "Složka") : (item.url.isFileURL ? NSWorkspace.shared.icon(forFile: item.url.path) : NSWorkspace.shared.icon(for: UTType(filenameExtension: item.fileExtension) ?? .data))
                    view.contentTintColor = item.isDirectory ? NSColor(red: 0.83, green: 0.58, blue: 0.13, alpha: 1) : nil
                } else {
                    view.image = NSImage(systemSymbolName: "arrow.up.circle.fill", accessibilityDescription: "Nadřazená složka")
                    view.contentTintColor = NSColor(red: 0.34, green: 0.61, blue: 0.23, alpha: 1)
                }
                return view
            }
            let cell = FileListCell()
            let text = NSTextField(labelWithString: "")
            text.font = .systemFont(ofSize: 13)
            text.lineBreakMode = .byTruncatingMiddle
            text.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(text)
            cell.textField = text
            NSLayoutConstraint.activate([
                text.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
                text.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -2),
                text.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
            ])
            switch column.identifier.rawValue {
            case "name":
                text.stringValue = item?.name ?? ".."
                text.setAccessibilityLabel(item?.name ?? "Nadřazená složka")
            case "size":
                text.stringValue = item.map { $0.isDirectory ? "<DIR>" : DisplayFormat.size($0.size, exact: format.exact) } ?? "<DIR>"
                text.alignment = .right
            case "modified": text.stringValue = item.map { DisplayFormat.date($0.modified, iso: format.iso) } ?? ""
            case "permissions": text.stringValue = item?.ownerPermissions ?? ""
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
            cell.toolTip = item?.url.path ?? "Nadřazená složka"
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
            let urls = Set(table.selectedRowIndexes.compactMap { entry(at: $0)?.url })
            owner.tab.selection = urls
            owner.tab.cursorURL = entry(at: table.selectedRow)?.url
            owner.tab.parentSelected = hasParent && table.selectedRowIndexes.contains(0) && urls.isEmpty
        }

        func tableView(_ tableView: NSTableView, sortDescriptorsDidChange oldDescriptors: [NSSortDescriptor]) {
            guard !updating, let descriptor = tableView.sortDescriptors.first,
                  let key = descriptor.key, let field = SortField(rawValue: key) else { return }
            activate()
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
                add("Náhled · F3", "preview")
                add("Upravit · F4", "edit")
                menu.addItem(.separator())
                add("Kopírovat… · F5", "copy", enabled: model.canTransferSelection)
                add("Přesunout… · F6", "move", enabled: model.canTransferSelection)
                add("Přejmenovat… · F2", "rename", enabled: !model.busy && model.selected.count == 1)
                add("Hromadně přejmenovat…", "batchRename", enabled: !model.busy && owner.tab.remote == nil)
                add(owner.tab.remote == nil ? "Do Koše… · F8" : "Smazat ze serveru… · F8", "trash", enabled: !model.busy)
                menu.addItem(.separator())
                add("Kopírovat cesty", "paths")
                add("Ukázat ve Finderu", "finder", enabled: owner.tab.remote == nil)
                menu.addItem(.separator())
            }
            add("Nová složka… · F7", "folder", enabled: !model.busy)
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
    var validateFiles: (([URL]) -> Bool)?
    var receiveFiles: (([URL]) -> Void)?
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
        highlighted = sender.draggingSourceOperationMask.contains(.copy) && validateFiles?(urls(sender)) == true
        return highlighted ? .copy : []
    }
    override func draggingExited(_ sender: NSDraggingInfo?) { highlighted = false }
    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        sender.draggingSourceOperationMask.contains(.copy) && validateFiles?(urls(sender)) == true
    }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        highlighted = false
        let files = urls(sender)
        guard sender.draggingSourceOperationMask.contains(.copy), validateFiles?(files) == true else { return false }
        receiveFiles?(files)
        return true
    }
    override func concludeDragOperation(_ sender: NSDraggingInfo?) { highlighted = false }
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
    var baseColor: NSColor = .labelColor
    override var backgroundStyle: NSView.BackgroundStyle {
        didSet { textField?.textColor = backgroundStyle == .emphasized ? .white : baseColor }
    }
}
