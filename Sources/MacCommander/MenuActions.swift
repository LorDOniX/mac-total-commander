import AppKit
import CommanderCore

enum ParentTarget { case current, other, both }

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
    var cursorEntry: FileEntry? {
        tab.visibleEntries.first { $0.url == tab.cursorURL } ?? selected.first
    }

    var hasSelectedFolder: Bool { selected.count == 1 && selected.first?.isDirectory == true }

    func openFromMenu() {
        if tab.parentSelected && preferences.showParent { goParent(.current) }
        else { openSelected() }
    }

    func markAll() {
        if let editor = focusedTextEditor { editor.selectAll(nil); return }
        tab.selection = Set(tab.visibleEntries.map(\.url)); tab.parentSelected = false
    }
    func unmarkAll() { tab.selection = []; tab.parentSelected = false }
    func invertSelection() { tab.selection = Set(tab.visibleEntries.map(\.url)).subtracting(tab.selection); tab.parentSelected = false }

    func toggleMark() {
        guard !tab.parentSelected else { return }
        guard let item = cursorEntry ?? tab.visibleEntries.first else { return }
        if tab.selection.contains(item.url) { tab.selection.remove(item.url) }
        else { tab.selection.insert(item.url) }
        tab.cursorURL = item.url
        tab.parentSelected = false
    }

    func markByPattern(select: Bool) {
        guard let pattern = prompt(select ? "Označit soubory podle masky" : "Zrušit označení podle masky",
                                   detail: "* = libovolný text, ? = jeden znak. Více masek oddělte středníkem. Označují se i odpovídající složky.",
                                   initial: "*", action: select ? "Označit" : "Odznačit") else { return }
        do {
            let matcher = try FileNamePattern(pattern)
            let matches = Set(tab.visibleEntries.filter { matcher.matches($0.name) }.map(\.url))
            if select { tab.selection.formUnion(matches) } else { tab.selection.subtract(matches) }
            tab.parentSelected = false
        } catch { alertMessage = error.localizedDescription }
    }

    func markExtension() {
        guard let item = cursorEntry, !item.isDirectory else { return }
        tab.selection.formUnion(tab.visibleEntries.filter { !$0.isDirectory && $0.fileExtension == item.fileExtension }.map(\.url))
        tab.parentSelected = false
    }

    func copyFiles() {
        if let editor = focusedTextEditor { editor.copy(nil); return }
        guard tab.remote == nil, !selected.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects(selected.map { $0.url as NSURL })
        message = "Soubory zkopírovány do schránky"
    }

    func clipboardFiles() -> [URL] {
        (NSPasteboard.general.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
    }

    func pasteFiles() {
        if let editor = focusedTextEditor { editor.paste(nil); return }
        guard canAddTransfer else { return }
        let sources = clipboardFiles()
        guard !sources.isEmpty else { message = "Ve schránce nejsou soubory."; return }
        let destination = tab.directory
        copyFiles(sources, to: destination)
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
        guard hasSelectedFolder, let url = selected.first?.url else { return }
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

    func selectSort(_ field: SortField) { tab.sort = field }

    func showProperties() {
        guard selected.count == 1, let item = selected.first else { return }
        if let remote = tab.remote {
            alertMessage = [item.name, remote.profile.host + item.url.path, DisplayFormat.size(item.size, exact: true),
                            "Vlastník: \(item.owner ?? "—")", "Skupina: \(item.group ?? "—")"].joined(separator: "\n")
            return
        }
        do {
            let attributes = try FileManager.default.attributesOfItem(atPath: item.url.path)
            let owner = attributes[.ownerAccountName] as? String ?? "—"
            let group = attributes[.groupOwnerAccountName] as? String ?? "—"
            let created = (attributes[.creationDate] as? Date).map { DisplayFormat.date($0, iso: preferences.isoDates) } ?? "—"
            alertMessage = "\(item.name)\n\nCesta: \(item.url.path)\nTyp: \(item.isSymbolicLink ? "Symbolický odkaz" : (item.isDirectory ? "Složka" : "Soubor"))\nVelikost: \(item.isDirectory ? "Spočítat přes View → Calculate size… (⌘⇧I)" : DisplayFormat.size(item.size, exact: true))\nVytvořeno: \(created)\nZměněno: \(DisplayFormat.date(item.modified, iso: preferences.isoDates))\nVlastník: \(owner)\nSkupina: \(group)\nPráva vlastníka: \(item.ownerPermissions)"
        } catch { alertMessage = error.localizedDescription }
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
