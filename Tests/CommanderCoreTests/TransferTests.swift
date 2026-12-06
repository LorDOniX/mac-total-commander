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

    @Test(arguments: [true, false]) func pauseDuringVerificationCanResumeOrCancel(resume: Bool) async throws {
        let root = fm.temporaryDirectory.appendingPathComponent("commander-pause-\(UUID().uuidString)")
        let target = root.appendingPathComponent("target")
        try fm.createDirectory(at: target, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let input = root.appendingPathComponent("source")
        let output = target.appendingPathComponent("source")
        let bytes = Data(repeating: 47, count: 2_500_000)
        try bytes.write(to: input)
        let cancellation = TransferCancellation()
        defer { cancellation.cancel() }
        let checkpoint = DispatchSemaphore(value: 0)
        let completed = DispatchSemaphore(value: 0)
        let task = Task.detached {
            defer { completed.signal() }
            return FileOperations.transfer([input], to: target, kind: .copy, collision: .fail,
                                           verifyCopy: true, cancellation: cancellation) { value in
                if value.verifying, value.comparedBytes == 1_048_576 {
                    cancellation.setPaused(true)
                    checkpoint.signal()
                }
            }
        }
        func signalled(_ semaphore: DispatchSemaphore, within seconds: Double) async -> Bool {
            await withCheckedContinuation { continuation in
                DispatchQueue.global().async {
                    continuation.resume(returning: semaphore.wait(timeout: .now() + seconds) == .success)
                }
            }
        }
        let paused = await signalled(checkpoint, within: 5)
        #expect(paused)
        #expect(!(await signalled(completed, within: 0.1)))
        #expect(!FileOperations.exists(output))
        if resume, paused { cancellation.setPaused(false) } else { cancellation.cancel() }
        let result = await task.value
        #expect(result.cancelled == !resume)
        #expect(result.failures.isEmpty)
        #expect(result.completed == (resume ? [input] : []))
        #expect(try fm.contentsOfDirectory(atPath: target.path) == (resume ? ["source"] : []))
        #expect(try Data(contentsOf: input) == bytes)
        if resume { #expect(try Data(contentsOf: output) == bytes) }
    }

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

    @Test(arguments: [false, true]) func recursiveCopyCountsBytesAndPreservesLinksAndMetadata(verify: Bool) throws {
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
            let report = FileOperations.transfer([folder], to: target, kind: .copy, collision: .fail, verifyCopy: verify) { recorded.record($0) }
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
            #expect(values.contains { $0.verifying && $0.currentPath == file.path && $0.comparedBytes > 0 } == verify)
            #expect(values.contains { !$0.preparing && $0.copiedBytes > 0 })
            #expect(values.last?.copiedBytes == Int64(data.count))
            #expect(values.last?.totalBytes == Int64(data.count))
            #expect(values.last?.processedItems == 1)
            #expect(zip(values, values.dropFirst()).allSatisfy { $0.copiedBytes <= $1.copiedBytes })
        }
    }

    @Test func verificationRefusesCorruptedStagingAndKeepsExistingTarget() throws {
        try sandbox { _, source, target in
            let input = source.appendingPathComponent("file.txt")
            try Data("abc".utf8).write(to: input)
            let existing = target.appendingPathComponent("file.txt")
            try Data("existing".utf8).write(to: existing)
            let report = FileOperations.transfer([input], to: target, kind: .copy, collision: .keepBoth, verifyCopy: true) { value in
                if value.verifying, value.comparisonBytes == 0,
                   let staging = try? FileManager.default.contentsOfDirectory(at: target, includingPropertiesForKeys: nil),
                   let temporary = staging.first(where: { $0.lastPathComponent.hasPrefix(".commander-transfer-") }) {
                    try? Data("xyz".utf8).write(to: temporary.appendingPathComponent("content"))
                }
            }
            #expect(report.completed.isEmpty)
            #expect(report.failures.count == 1)
            #expect(report.failures.first?.contains("Ověření kopie selhalo") == true)
            #expect(!report.cancelled)
            #expect(try Data(contentsOf: input) == Data("abc".utf8))
            #expect(try Data(contentsOf: existing) == Data("existing".utf8))
            #expect(!FileOperations.exists(target.appendingPathComponent("file (2).txt")))
        }
    }

    @Test func cancellationDuringVerificationLeavesOnlyCompletedCopies() throws {
        try sandbox { _, source, target in
            let first = source.appendingPathComponent("first")
            let second = source.appendingPathComponent("second")
            try Data("hotovo".utf8).write(to: first)
            let data = Data(repeating: 42, count: 2_500_000)
            try data.write(to: second)
            let cancellation = TransferCancellation()
            let report = FileOperations.transfer([first, second], to: target, kind: .copy, collision: .fail,
                                                 verifyCopy: true, cancellation: cancellation) { value in
                if value.verifying, value.currentPath == second.path, value.comparedBytes > 0 {
                    cancellation.cancel()
                }
            }
            #expect(report.cancelled)
            #expect(report.completed == [first])
            #expect(report.failures.isEmpty)
            #expect(try Data(contentsOf: target.appendingPathComponent("first")) == Data("hotovo".utf8))
            #expect(!FileOperations.exists(target.appendingPathComponent("second")))
            #expect(try Data(contentsOf: second) == data)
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
                case .ask: Issue.record("Tento test používá zásady bez dotazu.")
                }
                #expect(try Data(contentsOf: file) == bytes)
            }
        }
    }

    @Test(arguments: [TransferKind.copy, .move]) func perItemDecisionsKeepSkipAndReplace(kind: TransferKind) throws {
        try sandbox { _, source, target in
            let names = ["replace.txt", "skip.txt", "keep.txt", "folder"]
            let inputs = names.map { source.appendingPathComponent($0) }
            for name in names.dropLast() {
                try Data("new".utf8).write(to: source.appendingPathComponent(name))
                try Data("old".utf8).write(to: target.appendingPathComponent(name))
            }
            for parent in [source, target] {
                try fm.createDirectory(at: parent.appendingPathComponent("folder"), withIntermediateDirectories: false)
            }
            let decisions = ConflictResponses([
                "replace.txt": .replace, "skip.txt": .skip, "keep.txt": .keepBoth, "folder": .skip
            ])
            let report = FileOperations.transfer(inputs, to: target, kind: kind, collision: .ask,
                                                 cancellation: decisions.cancellation)
            #expect(decisions.conflicts.map(\.canReplace) == [true, true, true, false])
            #expect(report.completed == [inputs[0], inputs[2]])
            #expect(report.skipped == [inputs[1], inputs[3]])
            #expect(report.failures.isEmpty)
            #expect(try String(contentsOf: target.appendingPathComponent("replace.txt"), encoding: .utf8) == "new")
            #expect(try String(contentsOf: target.appendingPathComponent("skip.txt"), encoding: .utf8) == "old")
            #expect(try String(contentsOf: target.appendingPathComponent("keep.txt"), encoding: .utf8) == "old")
            #expect(try String(contentsOf: target.appendingPathComponent("keep (2).txt"), encoding: .utf8) == "new")
            #expect(FileOperations.exists(inputs[0]) == (kind == .copy))
            #expect(FileOperations.exists(inputs[1]))
        }
    }

    @Test func changedReplacementIsPresentedAgainAndCancellationPreservesIt() throws {
        try sandbox { _, source, target in
            let input = source.appendingPathComponent("file")
            let output = target.appendingPathComponent("file")
            try Data(repeating: 31, count: 1024 * 1024).write(to: input)
            try Data("old".utf8).write(to: output)
            let decisions = ConflictResponses(["file": .replace], cancelSecond: true)
            let report = FileOperations.transfer([input], to: target, kind: .move, collision: .ask,
                                                 cancellation: decisions.cancellation) { value in
                if value.copiedBytes > 0 { try? Data("different destination".utf8).write(to: output, options: .atomic) }
            }
            #expect(decisions.conflicts.count == 2)
            #expect(report.cancelled)
            #expect(report.completed.isEmpty)
            #expect(FileOperations.exists(input))
            #expect(try String(contentsOf: output, encoding: .utf8) == "different destination")
        }
    }

    @Test func changedDestinationDuringStagedMovePreservesSourcesAndStopsBatch() throws {
        try sandbox { root, source, target in
            let previous = root.appendingPathComponent("gone")
            let input = source.appendingPathComponent("file")
            let later = source.appendingPathComponent("later")
            try Data(repeating: 47, count: 1024 * 1024).write(to: input)
            try Data("later".utf8).write(to: later)
            try Data("existing".utf8).write(to: target.appendingPathComponent("file"))
            let decisions = ConflictResponses(["file": .replace])
            let report = FileOperations.transfer([input, later], to: target, kind: .move, collision: .ask,
                                                 cancellation: decisions.cancellation) { value in
                if value.copiedBytes > 0 && !FileOperations.exists(previous) {
                    try? FileManager.default.moveItem(at: target, to: previous)
                    try? FileManager.default.createDirectory(at: target, withIntermediateDirectories: false)
                }
            }
            #expect(report.interrupted)
            #expect(report.completed.isEmpty)
            #expect(FileOperations.exists(input) && FileOperations.exists(later))
            #expect(try fm.contentsOfDirectory(atPath: target.path).isEmpty)
            #expect(try String(contentsOf: previous.appendingPathComponent("file"), encoding: .utf8) == "existing")
        }
    }

    @Test func unwritableDestinationLeavesOriginalIntact() throws {
        try sandbox { _, source, target in
            let input = source.appendingPathComponent("file")
            try Data("original".utf8).write(to: input)
            try fm.setAttributes([.posixPermissions: 0o500], ofItemAtPath: target.path)
            defer { try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: target.path) }
            let report = FileOperations.transfer([input], to: target, kind: .move, collision: .fail)
            #expect(report.failures.count == 1)
            #expect(report.completed.isEmpty)
            #expect(try String(contentsOf: input, encoding: .utf8) == "original")
            #expect(try fm.contentsOfDirectory(atPath: target.path).isEmpty)
        }
    }

    @Test(arguments: [false, true]) func truncatedCopyIsNeverPublished(useFolder: Bool) throws {
        try sandbox { _, source, target in
            let folder = source.appendingPathComponent("folder")
            try fm.createDirectory(at: folder, withIntermediateDirectories: false)
            let input = (useFolder ? folder : source).appendingPathComponent("input.bin")
            let later = source.appendingPathComponent("later.bin")
            try Data(repeating: 47, count: 10_000).write(to: input)
            try Data("later".utf8).write(to: later)
            let first = useFolder ? folder : input
            let report = FileOperations.transfer([first, later], to: target, kind: .copy, collision: .fail,
                                                 beforeItem: { index, _ in
                if index == 0 { try Data("short".utf8).write(to: input) }
            })
            #expect(report.interrupted)
            #expect(report.completed.isEmpty)
            #expect(report.failures.count == 1)
            #expect(try fm.contentsOfDirectory(atPath: target.path).isEmpty)
            #expect(try String(contentsOf: input, encoding: .utf8) == "short")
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
            let decisions = ConflictResponses(["folder": .keepBoth])
            let interactive = FileOperations.transfer([folder], to: source, kind: .copy, collision: .ask,
                                                      cancellation: decisions.cancellation)
            #expect(interactive.completed == [folder])
            #expect(decisions.conflicts.map(\.canReplace) == [false])
            #expect(FileOperations.exists(source.appendingPathComponent("folder (3)/file")))
        }
    }
}

private final class ConflictResponses: @unchecked Sendable {
    let cancellation: TransferCancellation
    private let recorder: Recorder
    var conflicts: [TransferConflict] { recorder.storage.withLock { recorder.conflicts } }

    init(_ decisions: [String: TransferConflictDecision], cancelSecond: Bool = false) {
        let recorder = Recorder()
        self.recorder = recorder
        let cancellation = TransferCancellation { conflict in
            let count = recorder.storage.withLock {
                recorder.conflicts.append(conflict)
                return recorder.conflicts.count
            }
            if cancelSecond && count > 1 { recorder.cancellation?.cancel() }
            else { recorder.cancellation?.resolve(conflict.id, with: decisions[conflict.source.lastPathComponent] ?? .skip) }
        }
        self.cancellation = cancellation
        recorder.cancellation = cancellation
    }

    private final class Recorder: @unchecked Sendable {
        let storage = NSLock()
        var conflicts: [TransferConflict] = []
        weak var cancellation: TransferCancellation?
    }
}
