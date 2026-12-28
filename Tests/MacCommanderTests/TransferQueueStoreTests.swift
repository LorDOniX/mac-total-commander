import CommanderCore
import Foundation
import Testing
@testable import MacCommander

@MainActor
struct TransferQueueStoreTests {
    private func fixture() throws -> (URL, URL, URL, TransferQueueStore) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("commander-queue-store-\(UUID().uuidString)")
        let source = root.appendingPathComponent("source", isDirectory: true)
        let target = root.appendingPathComponent("target", isDirectory: true)
        for folder in [source, target] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        return (root, source, target, TransferQueueStore(url: root.appendingPathComponent("state/queue.json")))
    }

    @Test func restoresWaitingOrderAndOptionsButRequiresExplicitStart() async throws {
        let (root, source, target, store) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let copy = source.appendingPathComponent("žluťoučký soubor.txt")
        let move = source.appendingPathComponent("move.txt")
        try Data("copy".utf8).write(to: copy)
        try Data("move".utf8).write(to: move)
        let original = CommanderModel(queueStore: store)
        #expect(original.transferQueueStorageIssue == nil)
        original.transferQueuePaused = true
        original.startTransfer([copy], to: target, kind: .copy, collision: .keepBoth, verifyCopy: true)
        original.startTransfer([move], to: target, kind: .move, collision: .skip)
        original.startTransfer([copy], to: target, kind: .copy, collision: .fail)
        try #require(original.transferQueue.count == 3)
        original.removeQueuedTransfer(original.transferQueue[2].id)
        original.moveQueuedTransfer(original.transferQueue[1].id, by: -1)

        let restored = CommanderModel(queueStore: store)
        #expect(restored.transferQueuePaused)
        #expect(restored.transferHistory.isEmpty)
        #expect(restored.transferQueue.map(\.id) == original.transferQueue.map(\.id))
        #expect(restored.transferQueue.map(\.sources) == [[move], [copy]])
        #expect(restored.transferQueue.map(\.kind) == [.move, .copy])
        #expect(restored.transferQueue.map(\.collision) == [.skip, .keepBoth])
        #expect(restored.transferQueue.map(\.verifyCopy) == [false, true])
        #expect(restored.transferQueue.map(\.destination) == [target, target])
        restored.runNextTransfer()
        #expect(restored.activeTransfer == nil)
        #expect(try FileManager.default.contentsOfDirectory(atPath: target.path).isEmpty)

        restored.resumeTransfers()
        // The active move has already been removed from the stored queue.
        #expect(restored.activeTransfer?.sources == [move])
        #expect(try store.load().map(\.sources) == [[copy]])
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while restored.busy && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(restored.transferHistory.map(\.job.kind) == [.copy, .move])
        #expect(restored.transferHistory.allSatisfy { $0.report.failures.isEmpty })
        #expect(try store.load().isEmpty)
        #expect(try Data(contentsOf: target.appendingPathComponent(copy.lastPathComponent)) == Data("copy".utf8))
        #expect(try Data(contentsOf: target.appendingPathComponent(move.lastPathComponent)) == Data("move".utf8))
        #expect(!FileOperations.exists(move))
    }

    @Test func mergingMoveSurvivesARestart() async throws {
        let (root, source, target, store) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        for base in [source, target] {
            try FileManager.default.createDirectory(at: base.appendingPathComponent("album"), withIntermediateDirectories: false)
        }
        try Data("a".utf8).write(to: source.appendingPathComponent("album/a.txt"))
        let original = CommanderModel(queueStore: store)
        original.transferQueuePaused = true
        original.enqueueMerge(try FolderMergePlan.read(source: source.appendingPathComponent("album"), target: target.appendingPathComponent("album")),
                              kind: .move, collision: .ask)
        let restored = CommanderModel(queueStore: TransferQueueStore(url: store.url))
        #expect(restored.transferQueueStorageIssue == nil && restored.transferQueue.map(\.kind) == [.move])
        restored.resumeTransfers()
        for _ in 0..<400 where restored.busy { try await Task.sleep(for: .milliseconds(5)) }
        #expect(FileOperations.exists(target.appendingPathComponent("album/a.txt")))
        #expect(!FileOperations.exists(source.appendingPathComponent("album/a.txt")))
    }

    @Test func nameMaskSurvivesTheQueueAndRecovery() throws {
        let (root, source, target, store) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let files = ["a.txt", "b.txt"].map { source.appendingPathComponent($0) }
        let plain = QueuedTransfer(id: UUID(), sources: files, destination: target, kind: .copy, collision: .skip, verifyCopy: false)
        let encoded = try JSONEncoder().encode(plain)
        // Queues saved before masks existed have no such key.
        #expect(!String(decoding: encoded, as: UTF8.self).contains("nameMask"))
        #expect(!String(decoding: encoded, as: UTF8.self).contains("answer"))
        #expect(try JSONDecoder().decode(QueuedTransfer.self, from: encoded).nameMask == nil)
        var job = plain
        job.answer = .replaceOlder
        job.nameMask = "*.bak"
        #expect(job.destinationTitle == target.path + "/*.bak")
        try store.begin(job, waiting: [])
        try store.checkpoint(job, index: 0, staging: target.appendingPathComponent(".commander-transfer-\(UUID().uuidString)"))
        let restored = CommanderModel(queueStore: TransferQueueStore(url: store.url))
        restored.resolveTransferRecovery(keepRemaining: true, retryCurrent: true)
        #expect(restored.transferQueue.map(\.sources) == [[files[0]], [files[1]]])
        #expect(restored.transferQueue.allSatisfy { $0.nameMask == "*.bak" })
        #expect(restored.transferQueue.map(\.answer) == [nil, .replaceOlder])
    }

    @Test func failedDurableDequeueKeepsJobPausedAndPreventsFileChanges() throws {
        let (root, source, target, store) = try fixture()
        let fm = FileManager.default
        defer { try? fm.removeItem(at: root) }
        let file = source.appendingPathComponent("base.txt")
        try Data("abc".utf8).write(to: file)
        let model = CommanderModel(queueStore: store)
        model.transferQueuePaused = true
        model.startTransfer([file], to: target, kind: .move, collision: .fail)
        let state = store.url.deletingLastPathComponent()
        let backup = root.appendingPathComponent("backup")
        try fm.moveItem(at: state, to: backup)
        try Data().write(to: state)
        model.resumeTransfers()
        #expect(model.transferQueuePaused)
        #expect(model.transferQueue.count == 1)
        #expect(model.transferQueueStorageIssue != nil)
        #expect(model.activeTransfer == nil)
        #expect(FileOperations.exists(file))
        #expect(try fm.contentsOfDirectory(atPath: target.path).isEmpty)

        try fm.removeItem(at: state)
        try fm.moveItem(at: backup, to: state)
        model.stopAllTransfers()
        #expect(model.transferQueueStorageIssue == nil)
        #expect(model.transferQueue.isEmpty)
        #expect(try store.load().isEmpty)
    }

    @Test func unreadableFormatIsPreservedWhileNewInMemoryJobsRemainUsable() throws {
        let (root, source, target, store) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let data = Data(#"{"version":99,"waiting":[]}"#.utf8)
        try FileManager.default.createDirectory(at: store.url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: store.url)
        let model = CommanderModel(queueStore: store)
        #expect(model.transferQueueStorageIssue != nil)
        model.transferQueuePaused = true
        model.startTransfer([source.appendingPathComponent("file")], to: target, kind: .copy, collision: .skip)
        #expect(model.transferQueue.count == 1)
        #expect(try Data(contentsOf: store.url) == data)
    }

    @Test func interruptedMoveRestoresOnlyUntouchedItemsInFrontOfWaitingJobs() async throws {
        let (root, source, target, store) = try fixture()
        let fm = FileManager.default
        defer { try? fm.removeItem(at: root) }
        let files = ["done", "unknown", "untouched", "later"].map { source.appendingPathComponent($0) }
        for file in files { try Data(file.lastPathComponent.utf8).write(to: file) }
        let job = QueuedTransfer(id: UUID(), sources: Array(files.prefix(3)), destination: target,
                                 kind: .move, collision: .ask, verifyCopy: false)
        let waiting = QueuedTransfer(id: UUID(), sources: [files[3]], destination: target,
                                     kind: .copy, collision: .fail, verifyCopy: true)
        try store.begin(job, waiting: [waiting])
        let stage = target.appendingPathComponent(".commander-transfer-\(UUID().uuidString)")
        try store.checkpoint(job, index: 0, staging: stage)
        try fm.moveItem(at: files[0], to: target.appendingPathComponent("done"))
        try store.checkpoint(job, index: 1, staging: stage)
        try fm.createDirectory(at: stage, withIntermediateDirectories: false)
        try Data("partial".utf8).write(to: stage.appendingPathComponent("content"))

        let restored = CommanderModel(queueStore: TransferQueueStore(url: store.url))
        #expect(restored.transferRecovery?.currentSource == files[1])
        #expect(restored.transferRecovery?.remainingSources == [files[2]])
        #expect(restored.transferRecovery?.staging?.path == stage.path)
        restored.resumeTransfers()
        #expect(restored.activeTransfer == nil)
        restored.resolveTransferRecovery(keepRemaining: true)
        #expect(restored.transferRecovery == nil)
        #expect(restored.transferQueuePaused)
        #expect(restored.transferQueue.map(\.sources) == [[files[2]], [files[3]]])
        #expect(try store.load().last?.id == waiting.id)
        restored.resumeTransfers()
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while restored.busy && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(restored.transferHistory.count == 2)
        #expect(restored.transferHistory.allSatisfy { $0.report.failures.isEmpty })
        #expect(FileOperations.exists(files[1]))
        #expect(!FileOperations.exists(files[2]))
        #expect(try String(contentsOf: stage.appendingPathComponent("content"), encoding: .utf8) == "partial")
        #expect(try String(contentsOf: target.appendingPathComponent("done"), encoding: .utf8) == "done")
    }

    @Test func versionOneWaitingQueueRemainsReadable() throws {
        let (root, source, target, store) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let job = QueuedTransfer(id: UUID(), sources: [source.appendingPathComponent("old")], destination: target,
                                 kind: .copy, collision: .keepBoth, verifyCopy: false)
        try FileManager.default.createDirectory(at: store.url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let snapshot = TransferQueueStore.Snapshot(version: 1, waiting: [job], active: nil)
        try JSONEncoder().encode(snapshot).write(to: store.url)
        let model = CommanderModel(queueStore: store)
        #expect(model.transferRecovery == nil)
        #expect(model.transferQueuePaused)
        #expect(model.transferQueue.first?.id == job.id)
    }

    @Test func explicitlyRetryingCurrentItemQueuesItWithInteractiveCollisionHandling() throws {
        let (root, source, target, store) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let files = ["first", "current", "tail"].map { source.appendingPathComponent($0) }
        let job = QueuedTransfer(id: UUID(), sources: files, destination: target, kind: .copy,
                                 collision: .keepBoth, verifyCopy: true)
        try store.begin(job, waiting: [])
        try store.checkpoint(job, index: 1, staging: target.appendingPathComponent(".commander-transfer-\(UUID().uuidString)"))
        let model = CommanderModel(queueStore: store)
        model.resolveTransferRecovery(keepRemaining: true, retryCurrent: true)
        #expect(model.transferQueuePaused)
        #expect(model.activeTransfer == nil)
        #expect(model.transferQueue.map(\.sources) == [[files[1]], [files[2]]])
        #expect(model.transferQueue.map(\.collision) == [.ask, .keepBoth])
        #expect(model.transferQueue.map(\.verifyCopy) == [true, true])
        #expect(try store.restore().active == nil)
    }
}
