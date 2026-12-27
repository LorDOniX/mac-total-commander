import Foundation
import Testing
@testable import CommanderCore

private final class RecordedDirectoryChanges: @unchecked Sendable {
    private let lock = NSLock()
    private var changed: Set<URL> = []
    func record(_ change: DirectoryChange) { lock.withLock { changed.formUnion(change.directories) } }
    func contains(_ url: URL) -> Bool { lock.withLock { changed.contains(DirectoryMonitor.directoryURL(url)) } }
    func clear() { lock.withLock { changed = [] } }
}

struct DirectoryMonitorTests {
    private func waitFor(_ predicate: @Sendable () -> Bool) async -> Bool {
        let deadline = ContinuousClock.now.advanced(by: .seconds(6))
        while ContinuousClock.now < deadline {
            if predicate() { return true }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return predicate()
    }

    @Test func detectsCreationContentChangesRenameAndRemoval() async throws {
        let fm = FileManager()
        let root = fm.temporaryDirectory.appendingPathComponent("commander-observation-\(UUID().uuidString)").resolvingSymlinksInPath()
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: root) }
        let recorded = RecordedDirectoryChanges()
        let monitor = try DirectoryMonitor(directories: [root, root]) { recorded.record($0) }
        defer { monitor.cancel() }
        let file = root.appendingPathComponent("čeština.txt")
        try Data("initial".utf8).write(to: file)
        #expect(await waitFor { recorded.contains(root) })
        recorded.clear()
        // Write the existing inode, rather than replacing the directory entry atomically.
        let handle = try FileHandle(forWritingTo: file)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(" appended".utf8))
        try handle.synchronize()
        try handle.close()
        #expect(await waitFor { recorded.contains(root) })
        recorded.clear()
        let renamed = root.appendingPathComponent("renamed.txt")
        try fm.moveItem(at: file, to: renamed)
        #expect(await waitFor { recorded.contains(root) })
        recorded.clear()
        try fm.removeItem(at: renamed)
        #expect(await waitFor { recorded.contains(root) })
        #expect(try DirectoryReader.read(root, showHidden: true).isEmpty)
    }

    @Test func detectsDisappearanceAndRecreationAtSamePath() async throws {
        let fm = FileManager()
        let parent = fm.temporaryDirectory.appendingPathComponent("commander-recovery-\(UUID().uuidString)").resolvingSymlinksInPath()
        let folder = parent.appendingPathComponent("folder")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: parent) }
        let recorded = RecordedDirectoryChanges()
        let monitor = try DirectoryMonitor(directories: [folder]) { recorded.record($0) }
        defer { monitor.cancel() }
        try fm.removeItem(at: folder)
        #expect(await waitFor { recorded.contains(folder) })
        recorded.clear()
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        try Data("restored".utf8).write(to: folder.appendingPathComponent("restored.txt"))
        #expect(await waitFor { recorded.contains(folder) })
        #expect(try DirectoryReader.read(folder, showHidden: false).map(\.name) == ["restored.txt"])
    }

    @Test func missingNestedPathCanRecoverAndSymbolicPathIsMappedBack() async throws {
        let fm = FileManager()
        let parent = fm.temporaryDirectory.appendingPathComponent("commander-missing-\(UUID().uuidString)").resolvingSymlinksInPath()
        try fm.createDirectory(at: parent, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: parent) }
        let missing = parent.appendingPathComponent("missing/nested")
        let recorded = RecordedDirectoryChanges()
        let monitor = try DirectoryMonitor(directories: [missing]) { recorded.record($0) }
        defer { monitor.cancel() }
        try fm.createDirectory(at: missing, withIntermediateDirectories: true)
        #expect(await waitFor { recorded.contains(missing) })
        let alias = parent.appendingPathComponent("alias")
        try fm.createSymbolicLink(at: alias, withDestinationURL: missing)
        let linked = try DirectoryMonitor(directories: [alias]) { recorded.record($0) }
        defer { linked.cancel() }
        recorded.clear()
        try Data("data".utf8).write(to: missing.appendingPathComponent("file"))
        #expect(await waitFor { recorded.contains(alias) })
    }

    @Test func pathBoundariesAndListingDepthAreRespected() {
        let root = "/tmp/files"
        for path in [root, "/tmp", "/", "/tmp/files/file.txt", "/tmp/files/folder"] {
            #expect(DirectoryMonitor.affectsListing(eventPath: path, directoryPath: root))
        }
        for path in ["/tmp/files-other", "/tmp/files-other/item", "/tmp/files/folder/deep.txt", "/unrelated"] {
            #expect(!DirectoryMonitor.affectsListing(eventPath: path, directoryPath: root))
        }
        #expect(DirectoryMonitor.affectsListing(eventPath: "/file", directoryPath: "/"))
        #expect(!DirectoryMonitor.affectsListing(eventPath: "/folder/deep", directoryPath: "/"))
    }

    @Test func recursiveListingReceivesChangesFromNestedFolders() async throws {
        let fm = FileManager()
        let root = fm.temporaryDirectory.appendingPathComponent("commander-observation-flat-\(UUID().uuidString)")
            .resolvingSymlinksInPath()
        let nested = root.appendingPathComponent("one/two")
        try fm.createDirectory(at: nested, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let recorded = RecordedDirectoryChanges()
        let monitor = try DirectoryMonitor(directories: [root], recursiveDirectories: [root]) { recorded.record($0) }
        defer { monitor.cancel() }
        try Data("nested".utf8).write(to: nested.appendingPathComponent("new.txt"))
        #expect(await waitFor { recorded.contains(root) })
    }

    @Test func selectionSurvivesReorderingAndLosesOnlyDeletedURLs() {
        let a = URL(fileURLWithPath: "/folder/a")
        let b = URL(fileURLWithPath: "/folder/b")
        let c = URL(fileURLWithPath: "/folder/c")
        let reordered = DirectorySelection(selected: [a, b], cursor: b, parentSelected: false, visibleURLs: [c, b, a], hasParent: true)
        #expect(reordered.selected == [a, b])
        #expect(reordered.cursor == b)
        #expect(!reordered.parentSelected)
        let partial = DirectorySelection(selected: [a, b], cursor: b, parentSelected: false,
                                         previousURLs: [a, b, c], visibleURLs: [a, c], hasParent: true)
        #expect(partial.selected == [a])
        #expect(partial.cursor == c)
        let last = DirectorySelection(selected: [], cursor: c, parentSelected: false,
                                      previousURLs: [a, b, c], visibleURLs: [a, b], hasParent: true)
        #expect(last.cursor == b)
        let removed = DirectorySelection(selected: [a], cursor: a, parentSelected: false,
                                         previousURLs: [a], visibleURLs: [], hasParent: true)
        #expect(removed.selected.isEmpty)
        #expect(removed.cursor == nil)
        #expect(removed.parentSelected)
        let root = DirectorySelection(selected: [a], cursor: a, parentSelected: false, visibleURLs: [c], hasParent: false)
        #expect(root.selected.isEmpty)
        #expect(root.cursor == c)
        #expect(!root.parentSelected)
        let parent = DirectorySelection(selected: [], cursor: nil, parentSelected: true, visibleURLs: [a, b], hasParent: true)
        #expect(parent.parentSelected)
        #expect(parent.selected.isEmpty)
    }
}
