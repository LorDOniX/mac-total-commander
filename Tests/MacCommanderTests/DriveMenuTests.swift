import AppKit
import Foundation
import Testing
@testable import MacCommander

@MainActor
struct DriveMenuTests {
    @Test func listsPlacesAndOpensTheChosenDiskInItsPanel() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("commander-drives-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let disk = root.appendingPathComponent("Záloha")
        try FileManager.default.createDirectory(at: disk, withIntermediateDirectories: true)
        let model = CommanderModel()
        model.left = PaneState(paths: [root.path])
        model.right = PaneState(paths: [root.path])
        model.activeLeft = true
        let menu = model.driveMenu(left: false, volumes: [URL(fileURLWithPath: "/"), disk])
        #expect(menu.items.suffix(2).map(\.title) == ["Kořen disku /", "Záloha"])
        #expect(menu.items.contains { $0.title == "Domů" })
        menu.performActionForItem(at: menu.items.count - 1)
        #expect(!model.activeLeft)
        #expect(model.right.current.directory.lastPathComponent == "Záloha")
        #expect(model.left.current.directory.lastPathComponent == root.lastPathComponent)
    }

    @Test func missingDiskKeepsTheFolder() {
        let model = CommanderModel()
        let before = model.left.current.directory
        let menu = model.driveMenu(left: true, volumes: [URL(fileURLWithPath: "/Volumes/\(UUID().uuidString)")])
        menu.performActionForItem(at: menu.items.count - 1)
        #expect(model.left.current.directory == before && model.alertMessage != nil)
    }
}
