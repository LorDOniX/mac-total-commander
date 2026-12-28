import Foundation
import CommanderCore
import Testing
@testable import MacCommander

private final class TransferGate: @unchecked Sendable {
    private let condition = NSCondition()
    private var released = false
    private var starts: [UUID] = []
    var started: [UUID] { condition.lock(); defer { condition.unlock() }; return starts }
    func release() { condition.lock(); released = true; condition.broadcast(); condition.unlock() }
    func execute(_ job: QueuedTransfer, _ cancellation: TransferCancellation, _ progress: @escaping @Sendable (TransferProgress) -> Void) -> OperationReport {
        condition.lock()
        starts.append(job.id)
        if starts.count == 1 {
            let deadline = Date().addingTimeInterval(10)
            while !released && !cancellation.isCancelled && Date() < deadline {
                _ = condition.wait(until: Date().addingTimeInterval(0.02))
            }
        }
        condition.unlock()
        if cancellation.isCancelled { var report = OperationReport(); report.cancelled = true; return report }
        return FileOperations.transfer(job.sources, to: job.destination, kind: job.kind, collision: job.collision,
                                       verifyCopy: job.verifyCopy, cancellation: cancellation, progress: progress)
    }
}

@MainActor
struct TransferQueueTests {
    private func fixture() throws -> (URL, URL, URL, CommanderModel) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("commander-queue-\(UUID().uuidString)")
        let source = root.appendingPathComponent("source")
        let target = root.appendingPathComponent("target")
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: false)
        for name in ["first.txt", "second.txt", "third.txt"] { try Data(name.utf8).write(to: source.appendingPathComponent(name)) }
        let model = CommanderModel()
        model.left = PaneState(paths: [source.path])
        model.right = PaneState(paths: [target.path])
        return (root, source, target, model)
    }
    private func waitFor(_ predicate: () -> Bool) async -> Bool {
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while ContinuousClock.now < deadline {
            if predicate() { return true }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return predicate()
    }

    @Test func batchesRunInOrderAndKeepCapturedSourcesDestinationsAndPolicy() async throws {
        let (root, source, target, model) = try fixture()
        let gate = TransferGate()
        defer { gate.release(); try? FileManager.default.removeItem(at: root) }
        model.transferExecutor = { gate.execute($0, $1, $3) }
        let first = source.appendingPathComponent("first.txt")
        model.startTransfer([first], to: target, kind: .copy, collision: .skip)
        let firstID = model.activeTransfer!.id
        #expect(await waitFor { gate.started.count == 1 })
        let third = source.appendingPathComponent("third.txt")
        model.startTransfer([third], to: target, kind: .move, collision: .skip)
        let moveID = try #require(model.transferQueue.first?.id)
        model.startTransfer([first], to: target, kind: .copy, collision: .keepBoth, verifyCopy: true)
        let nextID = try #require(model.transferQueue.last?.id)
        model.moveQueuedTransfer(nextID, by: -1)
        #expect(model.transferQueue.map(\.id) == [nextID, moveID])
        model.right.current.navigate(source, showHidden: false)
        #expect(model.busy)
        #expect(model.transferQueue.count == 2)
        #expect(!FileOperations.exists(target.appendingPathComponent("first.txt")))
        gate.release()
        #expect(await waitFor { model.transferHistory.count == 3 && !model.busy })
        #expect(gate.started == [firstID, nextID, moveID])
        #expect(try Data(contentsOf: first) == Data(contentsOf: target.appendingPathComponent("first.txt")))
        #expect(try Data(contentsOf: first) == Data(contentsOf: target.appendingPathComponent("first (2).txt")))
        #expect(model.transferHistory.allSatisfy { $0.report.failures.isEmpty })
        #expect(model.transferHistory.map(\.job.verifyCopy) == [false, true, false])
        #expect(!FileOperations.exists(third))
        #expect(FileOperations.exists(target.appendingPathComponent("third.txt")))
    }

    @Test func pausingOnlyHoldsLaterBatchesUntilResume() async throws {
        let (root, source, target, model) = try fixture()
        let gate = TransferGate()
        defer { gate.release(); try? FileManager.default.removeItem(at: root) }
        model.transferExecutor = { gate.execute($0, $1, $3) }
        model.startTransfer([source.appendingPathComponent("first.txt")], to: target, kind: .copy, collision: .skip)
        #expect(await waitFor { gate.started.count == 1 })
        model.startTransfer([source.appendingPathComponent("second.txt")], to: target, kind: .move, collision: .skip)
        model.transferQueuePaused = true
        gate.release()
        #expect(await waitFor { !model.busy && model.transferHistory.count == 1 })
        #expect(gate.started.count == 1)
        #expect(model.transferQueue.count == 1)
        #expect(!FileOperations.exists(target.appendingPathComponent("second.txt")))
        model.resumeTransfers()
        #expect(await waitFor { !model.busy && model.transferHistory.count == 2 })
        #expect(FileOperations.exists(target.appendingPathComponent("second.txt")))
        #expect(!FileOperations.exists(source.appendingPathComponent("second.txt")))
    }

    @Test func failureStopsLaterBatchesUntilExplicitResumeAndRetainsReport() async throws {
        let (root, source, target, model) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        model.startTransfer([source.appendingPathComponent("missing")], to: target, kind: .copy, collision: .skip)
        model.startTransfer([source.appendingPathComponent("second.txt")], to: target, kind: .copy, collision: .skip)
        #expect(await waitFor { model.transferQueuePaused && !model.busy })
        #expect(model.transferQueue.count == 1)
        #expect(model.alertMessage != nil)
        #expect(model.transferHistory.first?.report.failures.count == 1)
        #expect(!FileOperations.exists(target.appendingPathComponent("second.txt")))
        model.alertMessage = nil
        model.resumeTransfers()
        #expect(await waitFor { !model.busy && model.transferHistory.count == 2 })
        #expect(FileOperations.exists(target.appendingPathComponent("second.txt")))
        #expect(model.transferHistory.contains { !$0.report.failures.isEmpty })
    }

    @Test func failureWithoutWaitingBatchesDoesNotHoldTheNextCopy() async throws {
        let (root, source, target, model) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        model.startTransfer([source.appendingPathComponent("missing")], to: target, kind: .copy, collision: .skip)
        #expect(await waitFor { model.alertMessage != nil && !model.busy })
        #expect(!model.transferQueuePaused)
        model.alertMessage = nil
        model.startTransfer([source.appendingPathComponent("second.txt")], to: target, kind: .copy, collision: .skip)
        #expect(await waitFor { FileOperations.exists(target.appendingPathComponent("second.txt")) && !model.busy })
    }

    @Test(arguments: [TransferCollision.skip, .keepBoth]) func copyMergesAFolderThatAlreadyExists(collision: TransferCollision) async throws {
        let (root, source, target, model) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        func write(_ text: String, _ base: URL, _ path: String) throws {
            let file = base.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: file)
        }
        try write("new", source, "album/a.txt")
        try write("deep", source, "album/sub/deep.txt")
        try write("branch", source, "album/only/new.txt")
        try write("old", target, "album/a.txt")
        try write("kept", target, "album/sub/kept.txt")
        model.activeLeft = true
        model.tab.refresh(showHidden: false)
        #expect(await waitFor { !model.tab.loading })
        let folder = try #require(model.tab.visibleEntries.first { $0.name == "album" }).url
        model.tab.selection = [folder]
        model.startCopy([folder, source.appendingPathComponent("first.txt")], to: target, collision: collision, verifyCopy: true)
        #expect(await waitFor { model.transferHistory.count == 3 && !model.busy && model.transferQueue.isEmpty })
        func read(_ path: String) -> String? { try? String(contentsOf: target.appendingPathComponent(path), encoding: .utf8) }
        #expect(read("album/a.txt") == "old")
        #expect(read("album/a (2).txt") == (collision == .keepBoth ? "new" : nil))
        #expect(read("album/sub/deep.txt") == "deep" && read("album/sub/kept.txt") == "kept")
        #expect(read("album/only/new.txt") == "branch" && read("first.txt") == "first.txt")
        #expect(!FileOperations.exists(target.appendingPathComponent("album (2)")))
        #expect(model.transferHistory.allSatisfy { $0.job.verifyCopy })
        #expect(await waitFor { !model.tab.loading })
        #expect(model.tab.selection == (collision == .skip ? [folder] : []))
        #expect(model.mergingFolders.isEmpty && model.alertMessage == nil)
    }

    @Test(arguments: [TransferConflictDecision.skip, .replace])
    func answerForAllCoversOneMergeAndNotTheNextCopy(decision: TransferConflictDecision) async throws {
        let (root, source, target, model) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let paths = ["album/a.txt", "album/b.txt", "album/sub/c.txt", "docs/d.txt"]
        for (base, text) in [(source, "new"), (target, "old")] {
            for path in paths + ["plain.txt"] {
                let file = base.appendingPathComponent(path)
                try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data(text.utf8).write(to: file)
            }
        }
        func contents() -> Set<String> {
            Set((paths + ["plain.txt"]).compactMap { try? String(contentsOf: target.appendingPathComponent($0), encoding: .utf8) })
        }
        model.startCopy(["album", "docs", "plain.txt"].map(source.appendingPathComponent), to: target, collision: .ask)
        #expect(await waitFor { model.transferConflict != nil })
        model.resolveTransferConflict(try #require(model.transferConflict), decision: decision, forAll: true)
        #expect(await waitFor { model.transferHistory.count == 4 && !model.busy && model.planningGroups.isEmpty })
        #expect(contents() == [decision == .replace ? "new" : "old"])
        #expect(model.transferConflict == nil && model.conflictAnswers.isEmpty)
        model.startCopy([source.appendingPathComponent("plain.txt")], to: target, collision: .ask)
        #expect(await waitFor { model.transferConflict != nil })
        model.stopAllTransfers()
        #expect(await waitFor { !model.busy })
    }

    @Test func replaceAllAsksWhenSourcesShareAName() async throws {
        let (root, source, target, model) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let files = ["one", "two"].map { source.appendingPathComponent("\($0)/first.txt") }
        for file in files {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(file.path.utf8).write(to: file)
        }
        try Data("old".utf8).write(to: target.appendingPathComponent("first.txt"))
        model.startTransfer(files, to: target, kind: .move, collision: .ask)
        #expect(await waitFor { model.transferConflict?.source == files[0] })
        model.resolveTransferConflict(try #require(model.transferConflict), decision: .replace, forAll: true)
        #expect(await waitFor { model.transferConflict?.source == files[1] })
        model.resolveTransferConflict(try #require(model.transferConflict), decision: .keepBoth)
        #expect(await waitFor { !model.busy })
        #expect(FileOperations.exists(target.appendingPathComponent("first (2).txt")))
    }

    @Test func copyIntoTheSameFolderStillKeepsBoth() async throws {
        let (root, source, _, model) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = source.appendingPathComponent("album")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        model.startCopy([folder], to: source, collision: .keepBoth)
        #expect(await waitFor { FileOperations.exists(source.appendingPathComponent("album (2)")) && !model.busy })
    }

    @Test func removingQueuedBatchAndStoppingAllNeverRunsRemainingSources() async throws {
        let (root, source, target, model) = try fixture()
        let gate = TransferGate()
        defer { gate.release(); try? FileManager.default.removeItem(at: root) }
        model.transferExecutor = { gate.execute($0, $1, $3) }
        model.startTransfer([source.appendingPathComponent("first.txt")], to: target, kind: .copy, collision: .skip)
        #expect(await waitFor { gate.started.count == 1 })
        model.startTransfer([source.appendingPathComponent("second.txt")], to: target, kind: .move, collision: .skip)
        model.startTransfer([source.appendingPathComponent("third.txt")], to: target, kind: .move, collision: .skip)
        model.removeQueuedTransfer(model.transferQueue[0].id)
        #expect(model.transferQueue.count == 1)
        model.stopAllTransfers()
        #expect(await waitFor { !model.busy })
        #expect(gate.started.count == 1)
        #expect(model.transferQueue.isEmpty)
        #expect(model.transferHistory.count == 3)
        #expect(model.transferHistory.allSatisfy { $0.report.cancelled })
        #expect(try FileManager.default.contentsOfDirectory(atPath: target.path).isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: source.path).count == 3)
    }

    @Test func cancellingActiveBatchStillAllowsNextBatchToRun() async throws {
        let (root, source, target, model) = try fixture()
        let gate = TransferGate()
        defer { gate.release(); try? FileManager.default.removeItem(at: root) }
        model.transferExecutor = { gate.execute($0, $1, $3) }
        model.startTransfer([source.appendingPathComponent("first.txt")], to: target, kind: .copy, collision: .skip)
        #expect(await waitFor { gate.started.count == 1 })
        model.startTransfer([source.appendingPathComponent("second.txt")], to: target, kind: .copy, collision: .skip)
        model.cancelTransfer()
        #expect(await waitFor { !model.busy && model.transferHistory.count == 2 })
        #expect(gate.started.count == 2)
        #expect(model.transferHistory.contains { $0.report.cancelled })
        #expect(!FileOperations.exists(target.appendingPathComponent("first.txt")))
        #expect(FileOperations.exists(target.appendingPathComponent("second.txt")))
    }

    @Test func cancellingMergeHoldsItsWaitingBranches() async throws {
        let (root, source, target, model) = try fixture()
        let gate = TransferGate()
        defer { gate.release(); try? FileManager.default.removeItem(at: root) }
        model.transferExecutor = { gate.execute($0, $1, $3) }
        for folder in [source, target] {
            try FileManager.default.createDirectory(at: folder.appendingPathComponent("nested"), withIntermediateDirectories: false)
        }
        let path = "nested/copied.txt"
        try Data().write(to: source.appendingPathComponent(path))
        model.enqueueMerge(try FolderMergePlan.read(source: source, target: target), collision: .skip)
        #expect(await waitFor { gate.started.count == 1 })
        model.cancelTransfer()
        #expect(await waitFor { !model.busy })
        #expect(model.transferQueuePaused)
        #expect(model.transferQueue.count == 1)
        #expect(!FileOperations.exists(target.appendingPathComponent(path)))
        model.resumeTransfers()
        #expect(await waitFor { !model.busy && model.transferQueue.isEmpty })
        #expect(FileOperations.exists(target.appendingPathComponent(path)))
    }

    @Test func unrelatedBusyOperationDoesNotAcceptTransfers() throws {
        let (root, source, target, model) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        model.busy = true
        model.startTransfer([source.appendingPathComponent("first.txt")], to: target, kind: .copy, collision: .skip)
        #expect(model.transferQueue.isEmpty)
        #expect(model.activeTransfer == nil)
        #expect(model.transferHistory.isEmpty)
    }
}
