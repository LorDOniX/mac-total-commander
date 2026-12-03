import Darwin
import Foundation
import Testing
@testable import CommanderCore

private final class RecordedProgress: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [TransferProgress] = []
    func record(_ value: TransferProgress) { lock.withLock { storage.append(value) } }
    var values: [TransferProgress] { lock.withLock { storage } }
}

struct TransferTests {
    private let fm = FileManager.default
    private func sandbox(_ work: (URL, URL, URL) throws -> Void) throws {
        let root = fm.temporaryDirectory.appendingPathComponent("commander-transfer-test-\(UUID().uuidString)")
        let source = root.appendingPathComponent("source")
        let target = root.appendingPathComponent("target")
        try fm.createDirectory(at: source, withIntermediateDirectories: true)
        try fm.createDirectory(at: target, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: root) }
        try work(root, source, target)
        #expect(try fm.contentsOfDirectory(atPath: target.path).allSatisfy { !$0.hasPrefix(".commander-transfer-") })
    }

    @Test func recursiveCopyCountsBytesAndPreservesLinksAndMetadata() throws {
        try sandbox { root, source, target in
            let folder = source.appendingPathComponent("žluťoučká složka")
            try fm.createDirectory(at: folder.appendingPathComponent("nested"), withIntermediateDirectories: true)
            let data = Data(repeating: 0x7f, count: 3 * 1024 * 1024)
            let file = folder.appendingPathComponent("nested/.hidden.bin")
            try data.write(to: file)
            try Data("venku".utf8).write(to: root.appendingPathComponent("outside"))
            try fm.createSymbolicLink(atPath: folder.appendingPathComponent("link").path, withDestinationPath: "../../outside")
            try fm.createSymbolicLink(atPath: folder.appendingPathComponent("broken").path, withDestinationPath: "missing")
            let date = Date(timeIntervalSince1970: 1_600_000_000)
            try fm.setAttributes([.posixPermissions: 0o640, .modificationDate: date], ofItemAtPath: file.path)
            let attribute = Data("metadata".utf8)
            #expect(attribute.withUnsafeBytes { setxattr(file.path, "com.maccommander.test", $0.baseAddress, $0.count, 0, 0) } == 0)
            let recorded = RecordedProgress()
            let report = FileOperations.transfer([folder], to: target, kind: .copy, collision: .fail) { recorded.record($0) }
            #expect(report.completed == [folder])
            #expect(report.failures.isEmpty)
            let output = target.appendingPathComponent(folder.lastPathComponent)
            let outputFile = output.appendingPathComponent("nested/.hidden.bin")
            #expect(try Data(contentsOf: outputFile) == data)
            #expect(try fm.destinationOfSymbolicLink(atPath: output.appendingPathComponent("link").path) == "../../outside")
            #expect(try fm.destinationOfSymbolicLink(atPath: output.appendingPathComponent("broken").path) == "missing")
            let attributes = try fm.attributesOfItem(atPath: outputFile.path)
            #expect((attributes[.posixPermissions] as? NSNumber)?.intValue == 0o640)
            #expect(abs((attributes[.modificationDate] as! Date).timeIntervalSince(date)) < 1)
            var copiedAttribute = Data(count: attribute.count)
            let length = copiedAttribute.withUnsafeMutableBytes { getxattr(outputFile.path, "com.maccommander.test", $0.baseAddress, $0.count, 0, 0) }
            #expect(length == attribute.count)
            #expect(copiedAttribute == attribute)
            let values = recorded.values
            #expect(values.contains { !$0.preparing && $0.copiedBytes > 0 })
            #expect(values.last?.copiedBytes == Int64(data.count))
            #expect(values.last?.totalBytes == Int64(data.count))
            #expect(values.last?.processedItems == 1)
            #expect(zip(values, values.dropFirst()).allSatisfy { $0.copiedBytes <= $1.copiedBytes })
        }
    }

    @Test func cancellationDuringCopyCleansStagingAndKeepsCompletedItems() throws {
        try sandbox { _, source, target in
            let small = source.appendingPathComponent("first.txt")
            try Data("dokončeno".utf8).write(to: small)
            let folder = source.appendingPathComponent("second")
            try fm.createDirectory(at: folder, withIntermediateDirectories: false)
            let large = folder.appendingPathComponent("large.bin")
            let data = Data(repeating: 0x41, count: 8 * 1024 * 1024)
            try data.write(to: large)
            let cancellation = TransferCancellation()
            let report = FileOperations.transfer([small, folder], to: target, kind: .copy, collision: .fail, cancellation: cancellation) { value in
                if value.currentPath == large.path && value.copiedBytes > 100_000 { cancellation.cancel() }
            }
            #expect(report.cancelled)
            #expect(report.completed == [small])
            #expect(report.failures.isEmpty)
            #expect(!FileOperations.exists(target.appendingPathComponent("second")))
            #expect(try Data(contentsOf: large) == data)
            #expect(try Data(contentsOf: target.appendingPathComponent("first.txt")) == Data(contentsOf: small))
        }
    }

    @Test func cancellationAfterDataBeforePublicationRemovesReadOnlyDirectories() throws {
        try sandbox { _, source, target in
            let folder = source.appendingPathComponent("read-only")
            let nested = folder.appendingPathComponent("nested")
            try fm.createDirectory(at: nested, withIntermediateDirectories: true)
            try Data("complete bytes".utf8).write(to: nested.appendingPathComponent("file"))
            try fm.setAttributes([.posixPermissions: 0o500], ofItemAtPath: nested.path)
            try fm.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder.path)
            defer {
                try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
                try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: nested.path)
            }
            let cancellation = TransferCancellation()
            let report = FileOperations.transfer([folder], to: target, kind: .copy, collision: .fail, cancellation: cancellation) { value in
                if !value.preparing && value.currentPath == folder.path && value.copiedBytes > 0 { cancellation.cancel() }
            }
            #expect(report.cancelled)
            #expect(report.completed.isEmpty)
            #expect(report.failures.isEmpty)
            #expect(try fm.contentsOfDirectory(atPath: target.path).isEmpty)
            #expect(try String(contentsOf: nested.appendingPathComponent("file"), encoding: .utf8) == "complete bytes")
        }
    }

    @Test func unsupportedFilesFailWithoutBlockingRestOfBatch() throws {
        try sandbox { _, source, target in
            let pipe = source.appendingPathComponent("pipe")
            #expect(mkfifo(pipe.path, 0o600) == 0)
            let file = source.appendingPathComponent("normal")
            try Data("data".utf8).write(to: file)
            let report = FileOperations.transfer([pipe, file], to: target, kind: .copy, collision: .skip)
            #expect(report.completed == [file])
            #expect(report.failures.count == 1)
            #expect(!FileOperations.exists(target.appendingPathComponent("pipe")))
            #expect(try Data(contentsOf: target.appendingPathComponent("normal")) == Data(contentsOf: file))
        }
    }

    @Test func cancelledBeforeStartDoesNotMoveOrCopyAnything() throws {
        try sandbox { _, source, target in
            let file = source.appendingPathComponent("file")
            try Data("source".utf8).write(to: file)
            for kind in [TransferKind.copy, .move] {
                let cancellation = TransferCancellation()
                cancellation.cancel()
                let report = FileOperations.transfer([file], to: target, kind: kind, collision: .keepBoth, cancellation: cancellation)
                #expect(report.cancelled)
                #expect(report.completed.isEmpty)
                #expect(report.failures.isEmpty)
                #expect(FileOperations.exists(file))
                #expect(try fm.contentsOfDirectory(atPath: target.path).isEmpty)
            }
        }
    }

    @Test func collisionsSkipOrKeepBothAcrossBatchIncludingDirectoriesAndDanglingLinks() throws {
        try sandbox { _, source, target in
            let file = source.appendingPathComponent("name.txt")
            try Data("new".utf8).write(to: file)
            try Data("old".utf8).write(to: target.appendingPathComponent("name.txt"))
            try fm.createSymbolicLink(atPath: target.appendingPathComponent("name (2).txt").path, withDestinationPath: "missing")
            let folder = source.appendingPathComponent("folder.with.dot")
            try fm.createDirectory(at: folder, withIntermediateDirectories: false)
            try fm.createDirectory(at: target.appendingPathComponent("folder.with.dot"), withIntermediateDirectories: false)
            let skipped = FileOperations.transfer([file, folder], to: target, kind: .move, collision: .skip)
            #expect(skipped.skipped == [file, folder])
            #expect(skipped.completed.isEmpty)
            #expect(skipped.failures.isEmpty)
            #expect(FileOperations.exists(file))
            let kept = FileOperations.transfer([file, folder], to: target, kind: .move, collision: .keepBoth)
            #expect(kept.completed == [file, folder])
            #expect(kept.failures.isEmpty)
            #expect(try String(contentsOf: target.appendingPathComponent("name.txt"), encoding: .utf8) == "old")
            #expect(try String(contentsOf: target.appendingPathComponent("name (3).txt"), encoding: .utf8) == "new")
            #expect(try fm.destinationOfSymbolicLink(atPath: target.appendingPathComponent("name (2).txt").path) == "missing")
            #expect(FileOperations.exists(target.appendingPathComponent("folder.with.dot (2)")))
            #expect(!FileOperations.exists(file))
            #expect(!FileOperations.exists(folder))
        }
    }

    @Test func targetAppearingDuringCopyIsNeverOverwritten() throws {
        for collision in [TransferCollision.fail, .skip, .keepBoth] {
            try sandbox { _, source, target in
                let file = source.appendingPathComponent("file.bin")
                let bytes = Data(repeating: 0x12, count: 1024 * 1024)
                try bytes.write(to: file)
                let concurrentTarget = target.appendingPathComponent("file.bin")
                let report = FileOperations.transfer([file], to: target, kind: .copy, collision: collision) { value in
                    if value.copiedBytes > 0 {
                        try? Data("other process".utf8).write(to: concurrentTarget, options: .withoutOverwriting)
                    }
                }
                #expect(try String(contentsOf: concurrentTarget, encoding: .utf8) == "other process")
                switch collision {
                case .fail: #expect(report.failures.count == 1)
                case .skip: #expect(report.skipped == [file])
                case .keepBoth:
                    #expect(report.completed == [file])
                    #expect(try Data(contentsOf: target.appendingPathComponent("file (2).bin")) == bytes)
                }
                #expect(try Data(contentsOf: file) == bytes)
            }
        }
    }

    @Test func keepBothDuplicatesInPlaceButStillRejectsDescendants() throws {
        try sandbox { _, source, _ in
            let folder = source.appendingPathComponent("folder")
            try fm.createDirectory(at: folder, withIntermediateDirectories: false)
            try Data("data".utf8).write(to: folder.appendingPathComponent("file"))
            let report = FileOperations.transfer([folder], to: source, kind: .copy, collision: .keepBoth)
            #expect(report.completed == [folder])
            #expect(try String(contentsOf: source.appendingPathComponent("folder (2)/file"), encoding: .utf8) == "data")
            #expect(FileOperations.transfer([folder], to: folder, kind: .copy, collision: .keepBoth).failures.count == 1)
            #expect(FileOperations.transfer([folder], to: source, kind: .move, collision: .keepBoth).failures.count == 1)
        }
    }
}
