import Foundation
import Testing
@testable import CommanderCore

struct RecursiveFilesTests {
    @Test func readsAllLevelsWithoutFoldersOrLinkTraversalAndRespectsHiddenSetting() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("commander-recursive-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: root) }
        for path in ["a/b", ".hidden", "empty"] {
            try fm.createDirectory(at: root.appendingPathComponent(path), withIntermediateDirectories: true)
        }
        for path in ["file.txt", "a/file.txt", "a/b/leaf.txt", ".dot", ".hidden/hidden.txt"] {
            try Data().write(to: root.appendingPathComponent(path))
        }
        try fm.createSymbolicLink(atPath: root.appendingPathComponent("a/b/loop").path, withDestinationPath: "../..")
        let visible = try DirectoryReader.readRecursiveFiles(root, showHidden: false)
        #expect(visible.entries.allSatisfy { !$0.isDirectory })
        #expect(visible.entries.filter { !$0.isSymbolicLink }.map(\.name).sorted() == ["file.txt", "file.txt", "leaf.txt"])
        #expect(visible.entries.filter(\.isSymbolicLink).count <= 1)
        #expect(visible.skipped == 0)
        let all = try DirectoryReader.readRecursiveFiles(root, showHidden: true)
        #expect(all.entries.filter { !$0.isSymbolicLink }.map(\.name).sorted() == [".dot", "file.txt", "file.txt", "hidden.txt", "leaf.txt"])
        let sorted = DirectoryReader.sorted(all.entries.filter { $0.name == "file.txt" }, by: .name, ascending: true)
        #expect(sorted.first?.url.deletingLastPathComponent().lastPathComponent == "a")
        #expect(throws: (any Error).self) { try DirectoryReader.readRecursiveFiles(root.appendingPathComponent("missing"), showHidden: false) }
    }
}
