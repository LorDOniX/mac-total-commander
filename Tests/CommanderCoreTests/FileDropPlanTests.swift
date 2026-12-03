import Foundation
import Testing
@testable import CommanderCore

struct FileDropPlanTests {
    @Test func preservesFileURLsAndDeduplicatesByFullPath() throws {
        let first = URL(fileURLWithPath: "/source/čeština a mezery.txt")
        let second = URL(fileURLWithPath: "/source/other.txt")
        let target = URL(fileURLWithPath: "/target", isDirectory: true)
        let plan = try FileDropPlan(sources: [first, second, first], destination: target)
        #expect(plan.sources == [first, second])
        #expect(plan.sources.first?.lastPathComponent == "čeština a mezery.txt")
        #expect(plan.destination.path == target.path)
        let literal = URL(fileURLWithPath: "/source/literal%00name")
        #expect(try FileDropPlan(sources: [literal], destination: target).sources.first?.lastPathComponent == "literal%00name")
    }

    @Test func rejectsNonFileAndMalformedInputsAsWholeBatch() throws {
        let file = URL(fileURLWithPath: "/source/file")
        let web = URL(string: "https://example.com/file")!
        let remoteHost = URL(string: "file://remote.invalid/source/file")!
        let relative = URL(string: "relative.txt")!
        let destination = URL(fileURLWithPath: "/target")
        for sources in [[], [web], [file, web], [remoteHost], [relative]] {
            #expect(throws: (any Error).self) { try FileDropPlan(sources: sources, destination: destination) }
        }
        #expect(throws: (any Error).self) { try FileDropPlan(sources: [file], destination: web) }
        #expect(throws: (any Error).self) { try FileDropPlan(sources: [file], destination: remoteHost) }
    }

    @Test func rejectsSameDirectorySelfAndDescendantsButAllowsSiblingPrefixes() throws {
        let source = URL(fileURLWithPath: "/source/folder")
        for destination in ["/source", "/source/.", "/source/folder", "/source/folder/nested"] {
            #expect(throws: (any Error).self) {
                try FileDropPlan(sources: [source], destination: URL(fileURLWithPath: destination))
            }
        }
        let sibling = try FileDropPlan(sources: [source], destination: URL(fileURLWithPath: "/source/folder-other"))
        #expect(sibling.sources == [source])
        #expect(throws: (any Error).self) {
            try FileDropPlan(sources: [URL(fileURLWithPath: "/")], destination: URL(fileURLWithPath: "/target"))
        }
    }

    @Test func copiedBatchKeepsSourcesAndHandlesEqualNamesFromDifferentFolders() throws {
        let fm = FileManager()
        let root = fm.temporaryDirectory.appendingPathComponent("commander-drop-test-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: root) }
        for folder in ["one", "two", "target"] {
            try fm.createDirectory(at: root.appendingPathComponent(folder), withIntermediateDirectories: true)
        }
        let one = root.appendingPathComponent("one/file.txt")
        let two = root.appendingPathComponent("two/file.txt")
        let target = root.appendingPathComponent("target")
        try Data("one".utf8).write(to: one)
        try Data("two".utf8).write(to: two)
        try Data("existing".utf8).write(to: target.appendingPathComponent("file.txt"))
        let plan = try FileDropPlan(sources: [one, two, one], destination: target)
        #expect(plan.sources.count == 2)
        let report = FileOperations.transfer(plan.sources, to: plan.destination, kind: .copy, collision: .keepBoth)
        #expect(report.completed.count == 2)
        #expect(report.failures.isEmpty)
        #expect(try String(contentsOf: one, encoding: .utf8) == "one")
        #expect(try String(contentsOf: two, encoding: .utf8) == "two")
        #expect(try String(contentsOf: target.appendingPathComponent("file.txt"), encoding: .utf8) == "existing")
        #expect(try String(contentsOf: target.appendingPathComponent("file (2).txt"), encoding: .utf8) == "one")
        #expect(try String(contentsOf: target.appendingPathComponent("file (3).txt"), encoding: .utf8) == "two")
    }
}
