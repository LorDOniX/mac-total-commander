import Foundation
import Testing
@testable import CommanderCore

struct FolderMergeTests {
    @Test func mergesNestedBranchesAndKeepsDestinationOnlyItems() throws {
        try FileOperationsTests().sandbox { root in
            let source = root.appendingPathComponent("zdroj")
            let target = root.appendingPathComponent("cíl")
            for folder in [source, target] {
                try FileManager.default.createDirectory(at: folder.appendingPathComponent("společná"), withIntermediateDirectories: true)
            }
            for (relative, value) in [("nový.txt", "přidáno"), ("společná/konflikt.txt", "nová data"), ("společná/nový.txt", "nový") ] {
                try Data(value.utf8).write(to: source.appendingPathComponent(relative))
            }
            for (relative, value) in [("společná/konflikt.txt", "původní"), ("společná/jen-v-cíli.txt", "zachovat")] {
                try Data(value.utf8).write(to: target.appendingPathComponent(relative))
            }
            let plan = try FolderMergePlan.read(source: source, target: target)
            #expect(plan.rows.first { $0.relativePath == "společná" }?.kind == .merge)
            #expect(plan.rows.first { $0.relativePath == "společná/konflikt.txt" }?.kind == .conflict)
            #expect(plan.batches.count == 2)
            for batch in plan.batches {
                let report = FileOperations.transfer(batch.sources, to: batch.destination.url, kind: .copy,
                                                     collision: .keepBoth, expectedDestination: batch.destination, beforeItem: { _, _ in })
                #expect(report.failures.isEmpty)
            }
            #expect(try String(contentsOf: target.appendingPathComponent("společná/konflikt.txt"), encoding: .utf8) == "původní")
            #expect(try String(contentsOf: target.appendingPathComponent("společná/konflikt (2).txt"), encoding: .utf8) == "nová data")
            #expect(try String(contentsOf: target.appendingPathComponent("společná/jen-v-cíli.txt"), encoding: .utf8) == "zachovat")
            #expect(FileOperations.exists(target.appendingPathComponent("společná/nový.txt")))
            #expect(FileOperations.exists(source.appendingPathComponent("nový.txt")))
        }
    }

    @Test func rejectsOverlapAndReplacingPreviewedDestination() throws {
        try FileOperationsTests().sandbox { root in
            let source = root.appendingPathComponent("source")
            let nested = source.appendingPathComponent("nested")
            let target = root.appendingPathComponent("target")
            try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: target, withIntermediateDirectories: false)
            try Data().write(to: source.appendingPathComponent("file"))
            #expect(throws: CommanderError.self) { try FolderMergePlan.read(source: source, target: nested) }
            let batch = try #require(FolderMergePlan.read(source: source, target: target).batches.first)
            try FileManager.default.moveItem(at: target, to: root.appendingPathComponent("old-target"))
            try FileManager.default.createDirectory(at: target, withIntermediateDirectories: false)
            let report = FileOperations.transfer(batch.sources, to: batch.destination.url, kind: .copy,
                                                 collision: .skip, expectedDestination: batch.destination, beforeItem: { _, _ in })
            #expect(report.interrupted)
            #expect(!FileOperations.exists(target.appendingPathComponent("file")))
        }
    }
}
