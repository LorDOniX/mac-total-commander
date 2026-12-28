import AppKit
import CommanderCore
import Foundation
import Testing
@testable import MacCommander

@MainActor
struct InlineRenameTests {
    private func entry(_ name: String, in root: URL) throws -> FileEntry {
        let file = root.appendingPathComponent(name)
        try Data().write(to: file)
        return try FileEntry(url: file)
    }
    private func fixture() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("commander-rename-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    @Test(arguments: [("žluťoučký.tar.gz", "žluťoučký.tar"), (".gitignore", ".gitignore"), ("bez přípony", "bez přípony")])
    func selectsTheNameWithoutExtension(name: String, selected: String) throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 60), styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let field = InlineRenameField(item: try entry(name, in: root)) { _ in }
        window.contentView?.addSubview(field)
        field.beginEditing()
        let editor = try #require(field.currentEditor())
        #expect((editor.string as NSString).substring(with: editor.selectedRange).precomposedStringWithCanonicalMapping == selected)
    }

    @Test func returnConfirmsAndEverythingElseCancelsOnce() throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let item = try entry("a.txt", in: root)
        let editor = NSTextView()
        editor.string = "b.txt"
        for (selector, expected) in [(#selector(NSResponder.insertNewline(_:)), "b.txt"), (#selector(NSResponder.cancelOperation(_:)), nil)] {
            var results: [String?] = []
            let field = InlineRenameField(item: item) { results.append($0) }
            #expect(field.control(field, textView: editor, doCommandBy: selector))
            field.controlTextDidEndEditing(Notification(name: NSControl.textDidEndEditingNotification))
            #expect(results == [expected])
        }
        let field = InlineRenameField(item: item) { _ in Issue.record("Plain typing must not finish the edit") }
        #expect(!field.control(field, textView: editor, doCommandBy: #selector(NSResponder.deleteBackward(_:))))
    }

    @Test func renameUsesTheListAndKeepsTheCursor() async throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        _ = try entry("a.txt", in: root)
        let model = CommanderModel()
        model.left = PaneState(paths: [root.path])
        model.activeLeft = true
        func wait(_ done: () -> Bool) async throws { for _ in 0..<300 where !done() { try await Task.sleep(for: .milliseconds(10)) } }
        model.tab.refresh(showHidden: false)
        try await wait { model.tab.visibleEntries.count == 1 && !model.tab.loading }
        model.tab.moveCursor(to: try #require(model.tab.visibleEntries.first).url)
        var asked: FileEntry?
        model.tab.renameInList = { asked = $0; return true }
        model.rename()
        let item = try #require(asked)
        #expect(item.name == "a.txt")
        model.rename(item, to: "b.txt")
        try await wait { model.cursorEntry?.name == "b.txt" }
        #expect(model.cursorEntry?.name == "b.txt")
        #expect(FileManager.default.fileExists(atPath: root.appendingPathComponent("b.txt").path))
    }

    @Test func editorFollowsItsRowAndClosesWhenTheItemDisappears() async throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        for name in ["b.txt", "c.txt"] { _ = try entry(name, in: root) }
        let model = CommanderModel()
        model.left = PaneState(paths: [root.path])
        model.activeLeft = true
        let tab = model.tab
        func wait(_ done: () -> Bool) async throws { for _ in 0..<300 where !done() { try await Task.sleep(for: .milliseconds(10)) } }
        func names() -> [String] { tab.visibleEntries.map(\.name) }
        tab.refresh(showHidden: false)
        try await wait { names() == ["b.txt", "c.txt"] && !tab.loading }
        func owner() -> CommanderFileTable { CommanderFileTable(model: model, tab: tab, isLeft: true, snapshot: .init(model: model, tab: tab, isLeft: true)) }
        let coordinator = CommanderFileTable.Coordinator(owner: owner())
        let table = FileListTable()
        table.addTableColumn(NSTableColumn(identifier: NSUserInterfaceItemIdentifier("name")))
        table.dataSource = coordinator
        coordinator.table = table
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 200), styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = table
        func update() {
            coordinator.owner = owner()
            coordinator.entries = tab.visibleEntries
            table.reloadData()
            coordinator.placeRenameField()
        }
        update()
        #expect(coordinator.beginRename(try #require(tab.visibleEntries.first)))
        let field = try #require(coordinator.renameField)
        let start = field.frame.minY

        _ = try entry("a.txt", in: root)
        tab.refresh(showHidden: false)
        try await wait { names().count == 3 && !tab.loading }
        update()
        #expect(field.frame.minY > start)
        #expect(field.superview === table)

        try FileManager.default.removeItem(at: root.appendingPathComponent("b.txt"))
        tab.refresh(showHidden: false)
        try await wait { names() == ["a.txt", "c.txt"] && !tab.loading }
        update()
        #expect(coordinator.renameField == nil)
        #expect(field.superview == nil)
        #expect(window.firstResponder === table)
    }

    @Test func existingNameIsReportedAndNothingChanges() async throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let item = try entry("a.txt", in: root)
        try Data("other".utf8).write(to: root.appendingPathComponent("b.txt"))
        let model = CommanderModel()
        model.left = PaneState(paths: [root.path])
        model.rename(item, to: "b.txt")
        for _ in 0..<300 where model.alertMessage == nil { try await Task.sleep(for: .milliseconds(10)) }
        #expect(model.alertMessage != nil)
        #expect(FileManager.default.fileExists(atPath: item.url.path))
        #expect(try String(contentsOf: root.appendingPathComponent("b.txt"), encoding: .utf8) == "other")
    }
}
