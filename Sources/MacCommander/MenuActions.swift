import AppKit
import CommanderCore

enum ParentTarget { case current, other, both }

extension NSPasteboard.PasteboardType {
    /// Marks files that a paste moves.
    static let commanderCut = Self("cz.makudera.maccommander.cut")
}

@MainActor extension CommanderModel {
    func handleTextShortcut(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        guard flags == .command || flags == [.command, .shift] else { return false }
        let responder = event.window?.firstResponder
        let editor = (responder as? NSTextView) ?? ((responder as? NSTextField)?.currentEditor() as? NSTextView)
        guard let editor else { return false }
        let key = event.charactersIgnoringModifiers?.lowercased()
        if flags == [.command, .shift] {
            guard key == "z" else { return false }
            editor.undoManager?.redo()
            return true
        }
        switch key {
        case "a": editor.selectAll(nil)
        case "c": editor.copy(nil)
        case "v": editor.paste(nil)
        case "x": editor.cut(nil)
        case "z": editor.undoManager?.undo()
        default: return false
        }
        return true
    }

    private var focusedTextEditor: NSTextView? {
        let window = NSApp.modalWindow ?? NSApp.keyWindow
        if let editor = window?.firstResponder as? NSTextView { return editor }
        if let field = window?.firstResponder as? NSTextField {
            if let editor = field.currentEditor() as? NSTextView { return editor }
            field.selectText(nil)
            return window?.firstResponder as? NSTextView
        }
        return nil
    }
    var cursorEntry: FileEntry? { tab.cursorEntry }

    var hasSelectedFolder: Bool { cursorEntry?.isDirectory == true }

    func openFromMenu() {
        if tab.parentSelected && preferences.showParent { goParent(.current) }
        else { openSelected() }
    }

    func markAll() {
        if let editor = focusedTextEditor { editor.selectAll(nil); return }
        tab.selection = Set(tab.visibleEntries.map(\.url))
    }
    func unmarkAll() { tab.selection = [] }
    func invertSelection() { tab.selection = Set(tab.visibleEntries.map(\.url)).subtracting(tab.selection) }

    func toggleMark() {
        guard let item = cursorEntry else { return }
        tab.flipMarks([item.url])
        if tab.selection.contains(item.url), item.isDirectory, !item.isSymbolicLink, item.url.isFileURL { tab.measureFolder(item.url) }
    }

    func markByPattern(select: Bool) {
        guard let pattern = prompt(select ? "Označit soubory podle masky" : "Zrušit označení podle masky",
                                   detail: "* = libovolný text, ? = jeden znak. Více masek oddělte středníkem, výjimky napište za |, například *.*|*.bak. Označují se i odpovídající složky.",
                                   initial: "*", action: select ? "Označit" : "Odznačit") else { return }
        do {
            let matcher = try FileNamePattern(pattern)
            let matches = Set(tab.visibleEntries.filter { matcher.matches($0.name) }.map(\.url))
            if select { tab.selection.formUnion(matches) } else { tab.selection.subtract(matches) }
        } catch { alertMessage = error.localizedDescription }
    }

    func markExtension() {
        guard let item = cursorEntry, !item.isDirectory else { return }
        tab.selection.formUnion(tab.visibleEntries.filter { !$0.isDirectory && $0.fileExtension == item.fileExtension }.map(\.url))
    }

    func copyFiles() {
        if let editor = focusedTextEditor { editor.copy(nil); return }
        guard tab.remote == nil, !selected.isEmpty else { return }
        writeFiles(to: .general)
        message = "Soubory zkopírovány do schránky"
    }

    func cutFiles() {
        if let editor = focusedTextEditor { editor.cut(nil); return }
        if let terminal, NSApp.keyWindow?.firstResponder === terminal.view { return }
        guard !selected.isEmpty else { return }
        guard tab.remote == nil else { message = "Vyjmutí funguje jen v místní složce. Pro přesun použijte F6."; return }
        writeFiles(to: .general, cut: true)
        message = "Soubory vyjmuty, vložením se přesunou"
    }

    func writeFiles(to pasteboard: NSPasteboard, cut: Bool = false) {
        pasteboard.clearContents()
        pasteboard.writeObjects(selected.map { $0.url as NSURL })
        // Text editors get the paths.
        pasteboard.addTypes([.string], owner: nil)
        pasteboard.setString(selected.map(\.url.path).joined(separator: "\n"), forType: .string)
        if cut {
            pasteboard.addTypes([.commanderCut], owner: nil)
            pasteboard.setData(Data(), forType: .commanderCut)
        }
    }

    func clipboardFiles(in pasteboard: NSPasteboard = .general) -> [URL] {
        (pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
    }

    func pasteFiles() {
        if let editor = focusedTextEditor { editor.paste(nil); return }
        pasteFiles(from: .general)
    }

    func pasteFiles(from pasteboard: NSPasteboard) {
        guard canAddTransfer else { return }
        let sources = clipboardFiles(in: pasteboard)
        guard !sources.isEmpty else { message = "Ve schránce nejsou soubory."; return }
        let destination = tab.directory
        guard pasteboard.types?.contains(.commanderCut) == true else { copyFiles(sources, to: destination); return }
        guard tab.remote == nil else { message = "Vyjmuté soubory lze vložit jen do místní složky. Pro přesun použijte F6."; return }
        // Items already in the destination stay where they are.
        let folder = destination.resolvingSymlinksInPath().path
        let moved = sources.filter { $0.deletingLastPathComponent().resolvingSymlinksInPath().path != folder }
        guard !moved.isEmpty else { message = "Vyjmuté soubory už v této složce jsou."; return }
        startMergingTransfer(moved, to: destination, kind: .move, collision: .ask)
        pasteboard.clearContents()
    }

    func copyNames(baseName: Bool = false) {
        guard !selected.isEmpty else { return }
        let names = selected.map { item in
            baseName && !item.isDirectory ? item.url.deletingPathExtension().lastPathComponent : item.name
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(names.joined(separator: "\n"), forType: .string)
        message = baseName ? "Názvy bez přípon zkopírovány" : "Názvy zkopírovány"
    }

    func openNatively() {
        if tab.remote != nil { openSelected(); return }
        let failed = selected.filter { !NSWorkspace.shared.open($0.url) }.map(\.name)
        if !failed.isEmpty { alertMessage = "Nelze otevřít: " + failed.joined(separator: ", ") }
    }

    func openWithChosenApplication() {
        let urls = selected.map(\.url)
        guard tab.remote == nil, !urls.isEmpty else { return }
        let panel = NSOpenPanel()
        panel.title = "Otevřít pomocí aplikace"
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        guard panel.runModal() == .OK, let application = panel.url else { return }
        NSWorkspace.shared.open(urls, withApplicationAt: application, configuration: .init()) { _, error in
            if let error { Task { @MainActor in self.alertMessage = error.localizedDescription } }
        }
    }

    func openSelectedInBothPanels() {
        guard hasSelectedFolder, let url = cursorEntry?.url else { return }
        let source = tab
        openLocation(url, from: source, in: other.current)
        source.navigate(url, showHidden: preferences.showHidden)
    }

    func revealInFinder() {
        guard tab.remote == nil else { return }
        NSWorkspace.shared.activateFileViewerSelecting(selected.isEmpty ? [tab.directory] : selected.map(\.url))
    }

    func goParent(_ target: ParentTarget) {
        let folders: [FolderTab]
        switch target {
        case .current: folders = [tab]
        case .other: folders = [other.current]
        case .both: folders = [left.current, right.current]
        }
        for folder in folders { folder.navigate(folder.parentDirectory, showHidden: preferences.showHidden) }
    }

    func selectSort(_ field: SortField) { tab.setSort(field) }

    func showProperties() {
        guard selected.count == 1, let item = selected.first else { return }
        if let remote = tab.remote {
            alertMessage = [item.name, remote.profile.host + item.url.path, DisplayFormat.size(item.size, exact: true),
                            "Vlastník: \(item.owner ?? "—")", "Skupina: \(item.group ?? "—")"].joined(separator: "\n")
            return
        }
        filePropertiesRequest = FilePropertiesRequest(file: item)
    }

    func addBookmark() {
        guard tab.remote == nil, let path = prompt("Přidat záložku", detail: "Cesta ke složce:", initial: tab.directory.path, action: "Přidat") else { return }
        do {
            let directory = try DirectoryReader.directory(at: path, relativeTo: tab.directory)
            if !preferences.favoritePaths.contains(directory.path) { preferences.favoritePaths.append(directory.path) }
        } catch { alertMessage = error.localizedDescription }
    }

    func chooseBookmarkFolders() {
        let panel = NSOpenPanel()
        panel.title = "Přidat složky do záložek"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        for url in panel.urls where !preferences.favoritePaths.contains(url.path) { preferences.favoritePaths.append(url.path) }
    }

    func closeMainWindow() {
        guard !busy else { return }
        mainWindow?.performClose(nil)
    }
}
