import CommanderCore
import Foundation

struct TransferRecovery: Codable, Sendable {
    let job: QueuedTransfer
    let currentIndex: Int?
    let stagingName: String?

    var currentSource: URL? { currentIndex.map { job.sources[$0] } }
    var remainingSources: [URL] { Array(job.sources.dropFirst(currentIndex.map { $0 + 1 } ?? 0)) }
    var staging: URL? { stagingName.map { job.destination.appendingPathComponent($0) } }
}

final class TransferQueueStore: @unchecked Sendable {
    struct Snapshot: Codable {
        let version: Int
        let waiting: [QueuedTransfer]
        let active: TransferRecovery?
    }

    private struct Checkpoint: Codable {
        let jobID: UUID
        let index: Int
        let stagingName: String
    }

    let url: URL
    private let lock = NSLock()
    private var snapshot = Snapshot(version: 2, waiting: [], active: nil)
    private var checkpointURL: URL { url.appendingPathExtension("active") }

    init(url: URL) { self.url = url }

    static var applicationSupport: Self {
        let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Mac Commander", isDirectory: true)
        return Self(url: directory.appendingPathComponent("transfer-queue.json"))
    }

    func load() throws -> [QueuedTransfer] { try readSnapshot().waiting }

    func restore() throws -> Snapshot {
        try lock.withLock {
            let restored = try readSnapshot()
            snapshot = restored
            return restored
        }
    }

    var active: TransferRecovery? { lock.withLock { snapshot.active } }

    func save(_ waiting: [QueuedTransfer]) throws {
        try lock.withLock { try write(waiting, active: snapshot.active) }
    }

    func begin(_ job: QueuedTransfer, waiting: [QueuedTransfer]) throws {
        try lock.withLock {
            guard snapshot.active == nil else { throw CommanderError.message("Fronta má rozpracovanou dávku.") }
            try write(waiting, active: TransferRecovery(job: job, currentIndex: nil, stagingName: nil))
        }
    }

    func checkpoint(_ job: QueuedTransfer, index: Int, staging: URL) throws {
        try lock.withLock {
            guard snapshot.active?.job.id == job.id else { throw CommanderError.message("Dávka už není ve frontě.") }
            let name = staging.lastPathComponent
            let data = try JSONEncoder().encode(Checkpoint(jobID: job.id, index: index, stagingName: name))
            try data.write(to: checkpointURL, options: .atomic)
            let active = TransferRecovery(job: job, currentIndex: index, stagingName: name)
            snapshot = Snapshot(version: 2, waiting: snapshot.waiting, active: active)
        }
    }

    func finish() throws {
        try lock.withLock { try clearActive(waiting: snapshot.waiting) }
    }

    func resolveRecovery(waiting: [QueuedTransfer]) throws {
        try lock.withLock { try clearActive(waiting: waiting) }
    }

    private func readSnapshot() throws -> Snapshot {
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return Snapshot(version: 2, waiting: [], active: nil)
        }
        var restored = try JSONDecoder().decode(Snapshot.self, from: data)
        if restored.version == 2, let active = restored.active,
           let checkpoint = try readCheckpoint(), checkpoint.jobID == active.job.id {
            let recovery = TransferRecovery(job: active.job, currentIndex: checkpoint.index, stagingName: checkpoint.stagingName)
            restored = Snapshot(version: 2, waiting: restored.waiting, active: recovery)
        }
        let jobs = restored.waiting + (restored.active.map { [$0.job] } ?? [])
        guard (restored.version == 2 || (restored.version == 1 && restored.active == nil)),
              Set(jobs.map(\.id)).count == jobs.count,
              jobs.allSatisfy({ job in
                  !job.sources.isEmpty && job.sources.allSatisfy(isLocalPath) && isLocalPath(job.destination) &&
                      (job.mergeDestination.map { $0.url.path == job.destination.path && job.kind == .copy } ?? true)
              }),
              restored.active.map(validRecovery) ?? true else {
            throw CommanderError.message("Uložená fronta nemá podporovaný formát.")
        }
        return restored
    }

    private func readCheckpoint() throws -> Checkpoint? {
        do {
            return try JSONDecoder().decode(Checkpoint.self, from: Data(contentsOf: checkpointURL))
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return nil
        }
    }

    private func clearActive(waiting: [QueuedTransfer]) throws {
        try write(waiting, active: nil)
        try? FileManager.default.removeItem(at: checkpointURL)
    }

    private func write(_ waiting: [QueuedTransfer], active: TransferRecovery?) throws {
        let updated = Snapshot(version: 2, waiting: waiting, active: active)
        let data = try JSONEncoder().encode(updated)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try data.write(to: url, options: .atomic)
        snapshot = updated
    }

    private func validRecovery(_ item: TransferRecovery) -> Bool {
        guard let index = item.currentIndex else { return item.stagingName == nil }
        let prefix = ".commander-transfer-"
        guard item.job.sources.indices.contains(index), let name = item.stagingName, name.hasPrefix(prefix) else { return false }
        return UUID(uuidString: String(name.dropFirst(prefix.count))) != nil
    }

    private func isLocalPath(_ url: URL) -> Bool {
        url.isFileURL && (url.host == nil || url.host == "" || url.host == "localhost") &&
            url.path.hasPrefix("/") && !url.path.utf8.contains(0)
    }
}
