import AppKit
import CommanderCore

enum ParentTarget { case current, other, both }

@MainActor extension CommanderModel {
    var cursorEntry: FileEntry? {
        tab.visibleEntries.first { $0.url == tab.cursorURL } ?? selected.first
    }

    var hasSelectedFolder: Bool { selected.count == 1 && selected.first?.isDirectory == true }

    func openFromMenu() {
        if tab.parentSelected && preferences.showParent { goParent(.current) }
        else { openSelected() }
    }

    func markAll() { tab.selection = Set(tab.visibleEntries.map(\.url)); tab.parentSelected = false }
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
        if let editor = NSApp.keyWindow?.firstResponder as? NSTextView { editor.copy(nil); return }
        guard !selected.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects(selected.map { $0.url as NSURL })
        message = "Soubory zkopírovány do schránky"
    }

    func clipboardFiles() -> [URL] {
        (NSPasteboard.general.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
    }

    func pasteFiles() {
        if let editor = NSApp.keyWindow?.firstResponder as? NSTextView { editor.paste(nil); return }
        guard !busy else { return }
        let sources = clipboardFiles()
        guard !sources.isEmpty else { message = "Ve schránce nejsou soubory."; return }
        let destination = tab.directory
        run("Vložení souborů") { FileOperations.transfer(sources, to: destination, kind: .copy) }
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
        let failed = selected.filter { !NSWorkspace.shared.open($0.url) }.map(\.name)
        if !failed.isEmpty { alertMessage = "Nelze otevřít: " + failed.joined(separator: ", ") }
    }

    func openWithChosenApplication() {
        let urls = selected.map(\.url)
        guard !urls.isEmpty else { return }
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
        left.current.navigate(url, showHidden: preferences.showHidden)
        right.current.navigate(url, showHidden: preferences.showHidden)
    }

    func revealInFinder() {
        NSWorkspace.shared.activateFileViewerSelecting(selected.isEmpty ? [tab.directory] : selected.map(\.url))
    }

    func goParent(_ target: ParentTarget) {
        let folders: [FolderTab]
        switch target {
        case .current: folders = [tab]
        case .other: folders = [other.current]
        case .both: folders = [left.current, right.current]
        }
        for folder in folders { folder.navigate(folder.directory.deletingLastPathComponent(), showHidden: preferences.showHidden) }
    }

    func selectSort(_ field: SortField) { tab.sort = field }

    func showProperties() {
        guard selected.count == 1, let item = selected.first else { return }
        do {
            let attributes = try FileManager.default.attributesOfItem(atPath: item.url.path)
            let owner = attributes[.ownerAccountName] as? String ?? "—"
            let group = attributes[.groupOwnerAccountName] as? String ?? "—"
            let created = (attributes[.creationDate] as? Date).map { DisplayFormat.date($0, iso: preferences.isoDates) } ?? "—"
            alertMessage = "\(item.name)\n\nCesta: \(item.url.path)\nTyp: \(item.isSymbolicLink ? "Symbolický odkaz" : (item.isDirectory ? "Složka" : "Soubor"))\nVelikost: \(item.isDirectory ? "Obsah složky se nepočítá" : DisplayFormat.size(item.size, exact: true))\nVytvořeno: \(created)\nZměněno: \(DisplayFormat.date(item.modified, iso: preferences.isoDates))\nVlastník: \(owner)\nSkupina: \(group)\nPráva vlastníka: \(item.ownerPermissions)"
        } catch { alertMessage = error.localizedDescription }
    }

    func addBookmark() {
        guard let path = prompt("Přidat záložku", detail: "Cesta ke složce:", initial: tab.directory.path, action: "Přidat") else { return }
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
