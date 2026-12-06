import CommanderCore
import Foundation
import Testing
@testable import MacCommander

@MainActor struct FolderComparisonSelectionTests {
    @Test func selectsOnlyVisibleDifferencesAndRejectsChangedTabs() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("compare-selection-\(UUID().uuidString)")
        let left = root.appendingPathComponent("left")
        let right = root.appendingPathComponent("right")
        defer { try? fm.removeItem(at: root) }
        for folder in [left, right] { try fm.createDirectory(at: folder, withIntermediateDirectories: true) }
        for name in ["left.txt", "filtered.txt"] { try Data().write(to: left.appendingPathComponent(name)) }
        try Data().write(to: right.appendingPathComponent("right.txt"))
        let model = CommanderModel()
        model.left = PaneState(paths: [left.path])
        model.right = PaneState(paths: [right.path])
        model.left.current.entries = try DirectoryReader.read(left, showHidden: true)
        model.right.current.entries = try DirectoryReader.read(right, showHidden: true)
        model.left.current.query = "left.txt"
        model.compareFolders()
        let request = try #require(model.comparisonRequest)
        let report = try FolderComparison.read(left: left, right: right, showHidden: request.showHidden)
        let differences = report.rows.filter { $0.status.isDifference }

        #expect(model.selectDifferences(differences, from: request))
        #expect(model.left.current.selectedEntries.map(\.name) == ["left.txt"])
        #expect(model.right.current.selectedEntries.map(\.name) == ["right.txt"])
        let replacement = FolderTab(directory: left)
        model.left.tabs.append(replacement)
        model.left.selectedID = replacement.id
        #expect(!model.selectDifferences(differences, from: request))
        #expect(replacement.selection.isEmpty)
    }

    @Test func recursiveDifferencesSelectVisibleAncestorOnTheAffectedSide() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("compare-ancestor-\(UUID().uuidString)")
        let left = root.appendingPathComponent("left")
        let right = root.appendingPathComponent("right")
        defer { try? fm.removeItem(at: root) }
        for side in [left, right] {
            try fm.createDirectory(at: side.appendingPathComponent("branch/deep"), withIntermediateDirectories: true)
        }
        try Data().write(to: left.appendingPathComponent("branch/deep/only-left"))
        let model = CommanderModel()
        model.left = PaneState(paths: [left.path])
        model.right = PaneState(paths: [right.path])
        model.left.current.entries = try DirectoryReader.read(left, showHidden: true)
        model.right.current.entries = try DirectoryReader.read(right, showHidden: true)
        model.compareFolders()
        let request = try #require(model.comparisonRequest)
        let report = try FolderComparison.read(left: left, right: right, showHidden: true, includeSubfolders: true)
        #expect(model.selectDifferences(report.rows.filter { $0.status.isDifference }, from: request))
        #expect(model.left.current.selectedEntries.map(\.name) == ["branch"])
        #expect(model.right.current.selection.isEmpty)
    }
}
