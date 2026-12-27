import AppKit
import CommanderCore
import Testing
@testable import MacCommander

@MainActor struct NameSearchTests {
    private func key(_ text: String, code: UInt16 = 0, flags: NSEvent.ModifierFlags = []) throws -> NSEvent {
        try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                                      windowNumber: 0, context: nil, characters: text,
                                      charactersIgnoringModifiers: text, isARepeat: false, keyCode: code))
    }

    @Test(arguments: [false, true])
    func selectsFirstVisiblePrefixAndOpensFolder(iconView: Bool) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("Čaj", isDirectory: true)
        let file = root.appendingPathComponent("Cesta domů.txt")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data().write(to: file)
        let model = CommanderModel()
        model.left = PaneState(paths: [root.path])
        model.activeLeft = true
        let tab = model.tab
        tab.iconView = iconView
        tab.entries = try [FileEntry(url: file), FileEntry(url: folder)]
        #expect(tab.parentSelected)
        tab.selection = [file]
        #expect(try tab.handleNameSearch(key("C", flags: .shift)))
        #expect(tab.cursorURL == folder && tab.selection == [file] && !tab.parentSelected)
        for character in "esta d" { _ = try tab.handleNameSearch(key(String(character))) }
        #expect(tab.cursorURL == file && tab.selection == [file])
        #expect(tab.visibleEntries.count == 2)
        _ = try tab.handleNameSearch(key("x"))
        #expect(tab.cursorURL == file && !tab.nameMatched)
        _ = try tab.handleNameSearch(key("\u{7f}", code: 51))
        #expect(tab.cursorURL == file && tab.nameMatched)
        _ = try tab.handleNameSearch(key("\u{1b}", code: 53))
        #expect(tab.namePrefix.isEmpty && tab.selection == [file] && tab.cursorURL == file)
        tab.query = "dom"
        _ = try tab.handleNameSearch(key("c"))
        #expect(tab.cursorURL == file)
        _ = try tab.handleNameSearch(key("\u{1b}", code: 53))
        #expect(tab.query == "dom")
        tab.query = ""
        _ = try tab.handleNameSearch(key("c"))
        #expect(try !tab.handleNameSearch(key("\r", code: 36)))
        model.openSelected()
        #expect(tab.directory == folder && tab.parentSelected && tab.namePrefix.isEmpty)
    }

    @Test func preservesSelectionShortcutsAndNavigation() throws {
        let tab = FolderTab(directory: FileManager.default.temporaryDirectory)
        for shortcut in [" ", "+", "-", "*"] {
            #expect(try !tab.handleNameSearch(key(shortcut)))
        }
        #expect(try !tab.handleNameSearch(key("\u{7f}", code: 51)))
        #expect(try !tab.handleNameSearch(key("f", flags: .command)))
        _ = try tab.handleNameSearch(key("a"))
        #expect(try !tab.handleNameSearch(key("\u{F701}", code: 125)))
        #expect(tab.namePrefix.isEmpty)
    }
}
