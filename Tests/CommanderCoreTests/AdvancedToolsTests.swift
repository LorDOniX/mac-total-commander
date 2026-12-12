import Foundation
import Testing
@testable import CommanderCore

struct AdvancedToolsTests {
    @Test func syncPreviewsBothDirectionsAndRejectsChangedDestination() throws {
        try FileOperationsTests().sandbox { root in
            let left = root.appendingPathComponent("left", isDirectory: true)
            let right = root.appendingPathComponent("right", isDirectory: true)
            for url in [left, right] { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false) }
            let conflict = right.appendingPathComponent("conflict.txt")
            try Data("right".utf8).write(to: conflict)
            try Data("left".utf8).write(to: left.appendingPathComponent("conflict.txt"))
            try Data("1".utf8).write(to: left.appendingPathComponent("left.txt"))
            try Data("2".utf8).write(to: right.appendingPathComponent("right.txt"))
            let sync = try FolderSyncPlan.read(left: left, right: right, direction: .both)
            let leftOnly = try #require(sync.rows.first { $0.path == "left.txt" })
            let rightOnly = try #require(sync.rows.first { $0.path == "right.txt" })
            let both = try #require(sync.rows.first { $0.path == "conflict.txt" })
            #expect(leftOnly.defaultDecision == .leftToRight)
            #expect(rightOnly.defaultDecision == .rightToLeft)
            #expect(both.defaultDecision == .skip)
            let copies = try [#require(leftOnly.left), #require(rightOnly.right)]
            let report = FolderSyncPlan.apply(copies, cancellation: TransferCancellation()) { _, _, _ in }
            #expect(report.completed.count == 2)
            #expect(try String(contentsOf: left.appendingPathComponent("right.txt"), encoding: .utf8) == "2")
            #expect(try String(contentsOf: right.appendingPathComponent("left.txt"), encoding: .utf8) == "1")
            try Data("changed".utf8).write(to: conflict)
            let rejected = FolderSyncPlan.apply([try #require(both.left)], cancellation: TransferCancellation()) { _, _, _ in }
            #expect(rejected.failures.count == 1)
            #expect(try String(contentsOf: conflict, encoding: .utf8) == "changed")
            let next = try FolderSyncPlan.read(left: left, right: right, direction: .leftToRight)
            let replacement = try #require(next.rows.first { $0.path == "conflict.txt" }?.left)
            let applied = FolderSyncPlan.apply([replacement], cancellation: TransferCancellation()) { _, _, _ in }
            #expect(applied.completed.count == 1)
            #expect(try String(contentsOf: conflict, encoding: .utf8) == "left")
        }
    }

    @Test func encryptedZipSupportsBrowsingExportAndExtractionLimit() throws {
        try FileOperationsTests().sandbox { root in
            let source = root.appendingPathComponent("folder", isDirectory: true)
            try FileManager.default.createDirectory(at: source, withIntermediateDirectories: false)
            let file = source.appendingPathComponent("žluťoučký.txt")
            let payload = Data(repeating: 81, count: 40_123)
            try payload.write(to: file)
            let archive = root.appendingPathComponent("protected.zip")
            let output = root.appendingPathComponent("whole")
            let export = root.appendingPathComponent("member")
            let key = "test AES zkouška!"
            try FileOperations.pack([source], to: archive, format: .zip, password: key)
            let entries = try FileOperations.archiveMembers(archive, password: key)
            let member = try #require(entries.first { $0.path == "folder/žluťoučký.txt" })
            #expect(!member.isDirectory)
            #expect(member.size == nil || member.size == Int64(payload.count))
            #expect(throws: (any Error).self) { try FileOperations.unpack(archive, to: output, password: "wrong") }
            #expect(throws: (any Error).self) { try FileOperations.unpack(archive, to: output, password: key, maximumBytes: 100) }
            #expect(!FileOperations.exists(output))
            try FileOperations.extractArchiveMember("folder/žluťoučký.txt", from: archive, to: export, password: key)
            #expect(try Data(contentsOf: export) == payload)
            try FileOperations.unpack(archive, to: output, password: key)
            #expect(try Data(contentsOf: output.appendingPathComponent("folder/žluťoučký.txt")) == payload)
        }
    }

    @Test func splitCombineVerifiesPartsAndPublishesOnlyCompleteOutput() throws {
        try FileOperationsTests().sandbox { root in
            let source = root.appendingPathComponent("název.txt")
            let parts = root.appendingPathComponent("parts")
            let output = root.appendingPathComponent("combined")
            let invalid = root.appendingPathComponent("invalid")
            let payload = Data("abcdefghijk".utf8)
            try payload.write(to: source)
            try FileParts.split(source, to: parts, partBytes: 4)
            let manifest = parts.appendingPathComponent(FileParts.manifestName)
            #expect(try FileParts.readManifest(manifest).parts.map(\.bytes) == [4, 4, 3])
            try FileParts.combine(manifest, to: output)
            #expect(try Data(contentsOf: output) == payload)
            try Data("XXXX".utf8).write(to: parts.appendingPathComponent("part-000002"))
            #expect(throws: (any Error).self) { try FileParts.combine(manifest, to: invalid) }
            #expect(!FileOperations.exists(invalid))
        }
    }

    @Test func appliesDatesAndModeAndUndoRefusesOccupiedName() throws {
        try FileOperationsTests().sandbox { root in
            let original = root.appendingPathComponent("original")
            try Data("source".utf8).write(to: original)
            let mode = try FileMetadata.Item(original)
            #expect(FileMetadata.apply(.permissions(0o640), to: [mode]).failures.isEmpty)
            let item = try FileMetadata.Item(original)
            #expect(item.mode == 0o640)
            let date = Date(timeIntervalSince1970: 1_610_000_000)
            #expect(FileMetadata.apply(.dates(.init(creation: date, modification: date, access: date)), to: [item]).failures.isEmpty)
            #expect(try FileMetadata.Item(original).dates.modification == date)
            #expect(try FileMetadata.Item(original).dates.creation == date)
            #expect(try FileMetadata.Item(original).dates.access == date)
            let undo = try RenameUndo.rename(original, to: "changed")
            try Data("other".utf8).write(to: original)
            #expect(throws: (any Error).self) { try undo.revert() }
            #expect(try String(contentsOf: original, encoding: .utf8) == "other")
            try FileManager.default.removeItem(at: original)
            try undo.revert()
            #expect(try String(contentsOf: original, encoding: .utf8) == "source")
        }
    }
}
