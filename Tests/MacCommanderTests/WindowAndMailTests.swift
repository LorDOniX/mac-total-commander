import CommanderCore
import Foundation
import Testing
@testable import MacCommander

@MainActor struct WindowAndMailTests {
    @Test func windowSessionsRestoreTheirOwnPanels() {
        let slot = Int.random(in: 1_000_000...2_000_000)
        defer { UserDefaults.standard.removeObject(forKey: "session.window.\(slot)") }
        let window = CommanderModel(windowSlot: slot)
        window.left = PaneState(paths: ["/tmp"])
        window.right = PaneState(paths: ["/Applications"])
        window.activeLeft = false
        window.saveSession()
        let restored = CommanderModel(windowSlot: slot)
        #expect(restored.session == window.session)
        #expect(restored.left !== window.left)
    }

    @Test func mailEligibilityFollowsSelectionAndBusyState() throws {
        let model = CommanderModel()
        let root = FileManager.default.temporaryDirectory
        let file = root.appendingPathComponent(UUID().uuidString)
        try Data().write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        model.tab.entries = try [FileEntry(url: file), FileEntry(url: root)]
        #expect(!model.canComposeEmail)
        model.tab.selection = [file]
        #expect(model.canComposeEmail)
        model.busy = true
        #expect(!model.canComposeEmail)
        model.busy = false
        model.tab.selection.insert(root)
        #expect(!model.canComposeEmail)
    }
}
