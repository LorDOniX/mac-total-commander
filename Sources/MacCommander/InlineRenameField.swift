import AppKit
import CommanderCore

/// The name editor placed over a row of the list. Return renames, Escape or losing the focus cancels.
final class InlineRenameField: NSTextField, NSTextFieldDelegate {
    let item: FileEntry
    private var onFinish: ((String?) -> Void)?

    init(item: FileEntry, onFinish: @escaping (String?) -> Void) {
        self.item = item
        self.onFinish = onFinish
        super.init(frame: .zero)
        stringValue = item.name
        font = .systemFont(ofSize: 13)
        isBordered = false
        focusRingType = .none
        drawsBackground = true
        backgroundColor = .white
        textColor = .black
        usesSingleLineMode = true
        cell?.isScrollable = true
        wantsLayer = true
        layer?.borderWidth = 1
        layer?.borderColor = NSColor.gray.cgColor
        delegate = self
        setAccessibilityLabel("Nový název položky \(item.name)")
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    /// Selects the name without its extension.
    func beginEditing() {
        window?.makeFirstResponder(self)
        currentEditor()?.selectedRange = NSRange(location: 0, length: (item.nameParts.stem as NSString).length)
    }

    func finish(_ name: String?) {
        guard let onFinish else { return }
        self.onFinish = nil
        onFinish(name)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(insertNewline(_:)): finish(textView.string)
        case #selector(cancelOperation(_:)), #selector(insertTab(_:)), #selector(insertBacktab(_:)): finish(nil)
        default: return false
        }
        return true
    }
    func controlTextDidEndEditing(_ notification: Notification) { finish(nil) }
}

@MainActor extension CommanderFileTable.Coordinator {
    /// Returns false when the row cannot be edited in place.
    func beginRename(_ item: FileEntry) -> Bool {
        renameField?.finish(nil)
        guard let table, let window = table.window, let row = row(of: item.url) else { return false }
        table.scrollRowToVisible(row)
        let field = InlineRenameField(item: item) { [weak self] name in
            guard let self, let field = self.renameField else { return }
            self.renameField = nil
            // Focus stays where the user moved it.
            let editing = field.currentEditor() != nil
            field.removeFromSuperview()
            if editing { window.makeFirstResponder(self.table) }
            if let name, name != item.name { self.owner.model.rename(item, to: name) }
        }
        renameField = field
        table.addSubview(field)
        placeRenameField()
        field.beginEditing()
        return true
    }

    /// Follows the row after a refresh, a missing item closes the editor.
    func placeRenameField() {
        guard let field = renameField, let table else { return }
        guard let row = row(of: field.item.url) else { field.finish(nil); return }
        let frames = ["name", "fileExtension"].compactMap { key -> NSRect? in
            let column = table.column(withIdentifier: NSUserInterfaceItemIdentifier(key))
            return column >= 0 && !table.tableColumns[column].isHidden ? table.frameOfCell(atColumn: column, row: row) : nil
        }
        // The inset keeps the text on the line of its row.
        field.frame = frames.dropFirst().reduce(frames[0]) { $0.union($1) }.insetBy(dx: 0, dy: 1.5)
    }

    private func row(of url: URL) -> Int? {
        owner.snapshot.listing.indexByURL[url].map { $0 + (hasParent ? 1 : 0) }
    }
}
