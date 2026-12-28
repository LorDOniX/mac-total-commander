import Darwin
import Foundation

public enum TransferCollision: String, Codable, Sendable { case fail, skip, keepBoth, ask }

public struct TransferConflict: Identifiable, Sendable {
    public let id = UUID()
    public let source: URL
    public let target: URL
    public let canReplace: Bool
    public let sourceDetails: Details?
    public let targetDetails: Details?

    public struct Details: Sendable {
        /// Only regular files have a size worth showing.
        public let bytes: Int64?
        public let modified: Date

        init?(_ identity: TransferFileIdentity?) {
            guard let identity else { return nil }
            bytes = identity.isRegular ? Int64(identity.size) : nil
            modified = Date(timeIntervalSince1970: Double(identity.modifiedSeconds) + Double(identity.modifiedNanos) / 1_000_000_000)
        }
    }

    public var targetIsOlder: Bool {
        guard let sourceDetails, let targetDetails else { return false }
        return targetDetails.modified < sourceDetails.modified
    }
    public var sourceIsOlder: Bool {
        guard let sourceDetails, let targetDetails else { return false }
        return sourceDetails.modified < targetDetails.modified
    }
}

public enum TransferConflictDecision: Sendable { case skip, keepBoth, replace, stop }

/// The worker waits at safe boundaries. Cancelling wakes a paused worker for cleanup.
public final class TransferCancellation: @unchecked Sendable {
    private let condition = NSCondition()
    private var cancelled = false
    private var paused = false
    private var conflict: TransferConflict?
    private var decision: TransferConflictDecision?
    private let onConflict: (@Sendable (TransferConflict) -> Void)?
    public init(onConflict: (@Sendable (TransferConflict) -> Void)? = nil) {
        self.onConflict = onConflict
    }

    public func resolve(_ id: UUID, with value: TransferConflictDecision) {
        condition.lock()
        defer { condition.unlock() }
        guard let conflict, conflict.id == id, decision == nil,
              value != .replace || conflict.canReplace else { return }
        decision = value
        condition.broadcast()
    }

    fileprivate func ask(_ value: TransferConflict) -> TransferConflictDecision {
        guard let onConflict else { return .skip }
        condition.lock()
        guard !cancelled else { condition.unlock(); return .stop }
        conflict = value
        condition.unlock()
        onConflict(value)
        condition.lock()
        defer {
            conflict = nil
            decision = nil
            condition.unlock()
        }
        while decision == nil && !cancelled { condition.wait() }
        return cancelled ? .stop : (decision ?? .stop)
    }
    public func cancel() {
        condition.lock()
        cancelled = true
        condition.broadcast()
        condition.unlock()
    }
    public var isCancelled: Bool {
        condition.lock()
        defer { condition.unlock() }
        return cancelled
    }
    public func setPaused(_ value: Bool) {
        condition.lock()
        paused = value
        if !value { condition.broadcast() }
        condition.unlock()
    }
    fileprivate func waitUntilRunning() -> Bool {
        condition.lock()
        defer { condition.unlock() }
        while paused && !cancelled { condition.wait() }
        return !cancelled
    }
}

public struct TransferProgress: Sendable {
    public var currentPath: String = ""
    public var processedItems = 0
    public var totalItems: Int
    public var copiedBytes: Int64 = 0
    public var totalBytes: Int64 = 0
    public var preparing = true
    public var verifying = false
    public var comparedBytes: Int64 = 0
    public var comparisonBytes: Int64 = 0
    public init(totalItems: Int) { self.totalItems = totalItems }
}

private enum TransferStopped: Error { case cancelled }
private struct TransferDestinationChanged: Error {}
private struct TransferStagingMismatch: LocalizedError {
    let path: String
    var errorDescription: String? { "Dočasná kopie má jiný typ nebo velikost: \(path)" }
}

struct TransferFileIdentity: Equatable, Sendable {
    let device: dev_t
    let inode: ino_t
    let mode: mode_t
    let size: off_t
    let modifiedSeconds: Int
    let modifiedNanos: Int

    init?(_ url: URL) {
        var attributes = stat()
        guard lstat(url.path, &attributes) == 0 else { return nil }
        device = attributes.st_dev
        inode = attributes.st_ino
        mode = attributes.st_mode
        size = attributes.st_size
        modifiedSeconds = attributes.st_mtimespec.tv_sec
        modifiedNanos = attributes.st_mtimespec.tv_nsec
    }

    var isRegular: Bool { mode & mode_t(S_IFMT) == mode_t(S_IFREG) }
    var isDirectory: Bool { mode & mode_t(S_IFMT) == mode_t(S_IFDIR) }
    func refersToSameObject(as other: Self?) -> Bool { other?.device == device && other?.inode == inode }
}

private final class CopyContext {
    let cancellation: TransferCancellation
    let update: (String, Int64) -> Void
    var copied: [String: Int64] = [:]
    var failure: Int32?

    init(cancellation: TransferCancellation, update: @escaping (String, Int64) -> Void) {
        self.cancellation = cancellation
        self.update = update
    }

    func callback(what: Int32, stage: Int32, state: copyfile_state_t?, source: UnsafePointer<CChar>?) -> Int32 {
        if !cancellation.waitUntilRunning() { return COPYFILE_QUIT }
        if stage == COPYFILE_ERR {
            failure = errno == 0 ? EIO : errno
            return COPYFILE_QUIT
        }
        let path = source.map { String(cString: $0) } ?? ""
        var delta: Int64 = 0
        if what == COPYFILE_COPY_DATA, stage == COPYFILE_PROGRESS, let state {
            var bytes: off_t = 0
            if copyfile_state_get(state, UInt32(COPYFILE_STATE_COPIED), &bytes) == 0 {
                delta = max(0, bytes - (copied[path] ?? 0))
                copied[path] = bytes
            }
        }
        update(path, delta)
        return cancellation.waitUntilRunning() ? COPYFILE_CONTINUE : COPYFILE_QUIT
    }
}

private let copyProgressCallback: copyfile_callback_t = { what, stage, state, source, _, opaque in
    guard let opaque else { return COPYFILE_QUIT }
    return Unmanaged<CopyContext>.fromOpaque(opaque).takeUnretainedValue()
        .callback(what: what, stage: stage, state: state, source: source)
}

extension FileOperations {
    /// Each top-level item is published only after a complete copy or an atomic move.
    public static func transfer(
        _ sources: [URL], to directory: URL, kind: TransferKind,
        collision: TransferCollision, verifyCopy: Bool = false, cancellation: TransferCancellation = TransferCancellation(),
        progress: @escaping @Sendable (TransferProgress) -> Void = { _ in }
    ) -> OperationReport {
        transfer(sources, to: directory, kind: kind, collision: collision, verifyCopy: verifyCopy,
                 cancellation: cancellation, beforeItem: { _, _ in }, progress: progress)
    }

    public static func transfer(
        _ sources: [URL], to directory: URL, kind: TransferKind,
        collision: TransferCollision, verifyCopy: Bool = false, cancellation: TransferCancellation = TransferCancellation(),
        expectedDestination: FolderMergePlan.Destination? = nil,
        synchronization: FolderSyncPlan.Step? = nil,
        nameMask: String? = nil,
        beforeItem: @Sendable (Int, URL) throws -> Void,
        progress: @escaping @Sendable (TransferProgress) -> Void = { _ in }
    ) -> OperationReport {
        let fm = FileManager()
        var report = OperationReport()
        var names = sources.map(\.lastPathComponent)
        if let nameMask {
            do { names = try TransferNameMask.names(for: names, mask: nameMask) }
            catch { report.failures.append(error.localizedDescription); return report }
        }
        func destinationIdentity() -> TransferFileIdentity? {
            TransferFileIdentity(directory.resolvingSymlinksInPath())
        }
        guard let destination = destinationIdentity(), destination.isDirectory else {
            report.failures.append("Cílová složka není dostupná: \(directory.path)")
            report.interrupted = true
            return report
        }
        do {
            if let expectedDestination {
                guard expectedDestination.url.path == directory.path else { throw TransferDestinationChanged() }
                try expectedDestination.validate()
            }
        } catch {
            report.failures.append("Cílová složka slučování se změnila: \(directory.path)")
            report.interrupted = true
            return report
        }
        func checkDestination() throws {
            guard destination.refersToSameObject(as: destinationIdentity()) else { throw TransferDestinationChanged() }
        }
        var status = TransferProgress(totalItems: sources.count)
        // Synchronous callbacks execute only on this worker. UI dispatch and throttling belong to the caller.
        func emit() { progress(status) }
        func checkCancellation() throws {
            if !cancellation.waitUntilRunning() { throw TransferStopped.cancelled }
        }
        struct InventoryEntry {
            let relativePath: String
            let type: FileAttributeType
            let size: Int64?
        }
        func inventory(of root: URL) throws -> (entries: [InventoryEntry], bytes: Int64) {
            var pending = [(url: root, relativePath: "")]
            var entries: [InventoryEntry] = []
            var bytes: Int64 = 0
            while let (item, path) = pending.popLast() {
                try checkCancellation()
                let attributes = try fm.attributesOfItem(atPath: item.path)
                guard let type = attributes[.type] as? FileAttributeType,
                      [.typeDirectory, .typeRegular, .typeSymbolicLink].contains(type) else {
                    throw CommanderError.message("Nepodporovaný typ souboru: \(item.path)")
                }
                let size = type == .typeRegular ? (attributes[.size] as? NSNumber)?.int64Value : nil
                entries.append(InventoryEntry(relativePath: path, type: type, size: size))
                bytes += size ?? 0
                if type == .typeDirectory {
                    let prefix = path.isEmpty ? "" : path + "/"
                    pending += try fm.contentsOfDirectory(at: item, includingPropertiesForKeys: nil).map {
                        ($0, prefix + $0.lastPathComponent)
                    }
                }
            }
            return (entries, bytes)
        }
        func checkStagedInventory(_ entries: [InventoryEntry], at root: URL) throws {
            for entry in entries {
                try checkCancellation()
                let url = entry.relativePath.isEmpty ? root : root.appendingPathComponent(entry.relativePath)
                guard let attributes = try? fm.attributesOfItem(atPath: url.path),
                      attributes[.type] as? FileAttributeType == entry.type,
                      entry.size.map({ (attributes[.size] as? NSNumber)?.int64Value == $0 }) ?? true else {
                    throw TransferStagingMismatch(path: entry.relativePath.isEmpty ? status.currentPath : entry.relativePath)
                }
            }
        }
        var inventories: [(entries: [InventoryEntry], bytes: Int64)?] = []
        emit()
        for source in sources {
            if cancellation.isCancelled { report.cancelled = true; return report }
            status.currentPath = source.path
            emit()
            do {
                let planned = try inventory(of: source)
                inventories.append(planned)
                status.totalBytes += planned.bytes
            } catch is TransferStopped {
                report.cancelled = true
                return report
            } catch {
                report.failures.append("\(source.lastPathComponent): \(error.localizedDescription)")
                if isStorageUnavailable(error) {
                    report.interrupted = true
                    return report
                }
                inventories.append(nil)
            }
        }
        status.preparing = false
        emit()
        for (index, source) in sources.enumerated() {
            let staging = directory.appendingPathComponent(".commander-transfer-\(UUID().uuidString)")
            if cancellation.isCancelled { report.cancelled = true; break }
            do { try beforeItem(index, staging) }
            catch {
                report.failures.append("Rozpracovanou dávku nelze uložit: \(error.localizedDescription)")
                report.cancelled = true
                report.interrupted = true
                break
            }
            do {
                try checkCancellation()
                try checkDestination()
                status.currentPath = source.path
                status.processedItems = index
                emit()
                guard let (entries, bytes) = inventories[index] else { continue }
                let attributes = try fm.attributesOfItem(atPath: source.path)
                let isDirectory = attributes[.type] as? FileAttributeType == .typeDirectory
                let sourceIdentity = TransferFileIdentity(source)
                let sourcePath = source.deletingLastPathComponent().resolvingSymlinksInPath()
                    .appendingPathComponent(source.lastPathComponent).standardizedFileURL.path
                let destinationParent = directory.resolvingSymlinksInPath().standardizedFileURL.path
                let original = directory.appendingPathComponent(names[index])
                let originalPath = original.deletingLastPathComponent().resolvingSymlinksInPath()
                    .appendingPathComponent(original.lastPathComponent).standardizedFileURL.path
                guard !(isDirectory && (destinationParent == sourcePath || destinationParent.hasPrefix(sourcePath + "/"))),
                      sourcePath != originalPath || (kind == .copy && [.keepBoth, .ask].contains(collision)) else {
                    throw CommanderError.message("Nelze kopírovat ani přesouvat položku do sebe nebo její podsložky.")
                }
                var number = 1
                var keepBoth = collision == .keepBoth
                var replacement: TransferFileIdentity?
                func candidate() -> URL {
                    guard number > 1 else { return original }
                    let ext = isDirectory ? "" : original.pathExtension
                    let base = ext.isEmpty ? original.lastPathComponent : original.deletingPathExtension().lastPathComponent
                    return directory.appendingPathComponent("\(base) (\(number))" + (ext.isEmpty ? "" : ".\(ext)"))
                }
                func availableTarget() throws -> URL? {
                    replacement = nil
                    if let synchronization {
                        try synchronization.check(source: source, target: original)
                        replacement = synchronization.targetVersion
                        return original
                    }
                    while exists(candidate()) {
                        try checkCancellation()
                        if keepBoth { number += 1; continue }
                        switch collision {
                        case .fail: throw CommanderError.message("Cíl již existuje: \(candidate().lastPathComponent). Nic nebylo přepsáno.")
                        case .skip: return nil
                        case .keepBoth: number += 1
                        case .ask:
                            let target = candidate()
                            let identity = TransferFileIdentity(target)
                            let canReplace = sourceIdentity?.isRegular == true && identity?.isRegular == true &&
                                sourceIdentity?.refersToSameObject(as: identity) == false
                            let conflict = TransferConflict(source: source, target: target, canReplace: canReplace,
                                                            sourceDetails: .init(sourceIdentity), targetDetails: .init(identity))
                            switch cancellation.ask(conflict) {
                            case .skip: return nil
                            case .stop: throw TransferStopped.cancelled
                            case .keepBoth: keepBoth = true; number += 1
                            case .replace: replacement = identity; return target
                            }
                        }
                    }
                    return candidate()
                }
                guard var target = try availableTarget() else {
                    report.skipped.append(source)
                    status.totalBytes -= bytes
                    continue
                }
                var copiedThisItem: Int64 = 0
                // Fast, atomic move on the same filesystem; never overwrite, even if a target appears meanwhile.
                if kind == .move {
                    var finished = false
                    var moved = false
                    while replacement == nil {
                        try checkCancellation()
                        try checkDestination()
                        if renamex_np(source.path, target.path, UInt32(RENAME_EXCL)) == 0 {
                            report.completed.append(source)
                            finished = true
                            moved = true
                            break
                        }
                        let code = errno
                        if code == EXDEV { break }
                        if code == EEXIST {
                            guard let next = try availableTarget() else { report.skipped.append(source); finished = true; break }
                            target = next
                            continue
                        }
                        throw NSError(domain: NSPOSIXErrorDomain, code: Int(code))
                    }
                    if finished {
                        if moved { status.copiedBytes += bytes }
                        else { status.totalBytes -= bytes }
                        continue
                    }
                }
                try checkDestination()
                try fm.createDirectory(at: staging, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
                let stagingIdentity = TransferFileIdentity(staging)
                var preserveStaging = false
                defer {
                    if !preserveStaging {
                        do {
                            try checkDestination()
                            guard stagingIdentity?.refersToSameObject(as: TransferFileIdentity(staging)) == true else {
                                throw CommanderError.message("Dočasná složka už není dostupná.")
                            }
                            try removeTransferStaging(staging)
                        }
                        catch { report.failures.append("Úklid dočasné kopie \(staging.path): \(error.localizedDescription)") }
                    }
                }
                let payload = staging.appendingPathComponent("content")
                guard let state = copyfile_state_alloc() else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(ENOMEM)) }
                defer { copyfile_state_free(state) }
                let context = CopyContext(cancellation: cancellation) { path, delta in
                    copiedThisItem += delta
                    status.copiedBytes += delta
                    if !path.isEmpty { status.currentPath = path }
                    emit()
                }
                let opaque = Unmanaged.passUnretained(context).toOpaque()
                guard copyfile_state_set(state, UInt32(COPYFILE_STATE_STATUS_CTX), opaque) == 0,
                      copyfile_state_set(state, UInt32(COPYFILE_STATE_STATUS_CB), unsafeBitCast(copyProgressCallback, to: UnsafeRawPointer.self)) == 0 else {
                    throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
                }
                let flags = copyfile_flags_t(COPYFILE_ALL | COPYFILE_RECURSIVE | COPYFILE_NOFOLLOW | COPYFILE_EXCL)
                let result = copyfile(source.path, payload.path, state, flags)
                let copyError = errno
                // Keep callback context alive throughout the C operation.
                withExtendedLifetime(context) {}
                try checkCancellation()
                try checkDestination()
                if result != 0 || context.failure != nil {
                    throw NSError(domain: NSPOSIXErrorDomain, code: Int(context.failure ?? (copyError == 0 ? EIO : copyError)))
                }
                try checkStagedInventory(entries, at: payload)
                if verifyCopy || kind == .move {
                    status.verifying = true
                    status.comparedBytes = 0
                    status.comparisonBytes = 0
                    status.currentPath = source.path
                    emit()
                    defer { status.verifying = false }
                    do {
                        try verifyStagedCopy(source, payload, isCancelled: { !cancellation.waitUntilRunning() }) { path, compared, total in
                            status.currentPath = path
                            status.comparedBytes = compared
                            status.comparisonBytes = total
                            emit()
                        }
                    } catch is CancellationError {
                        throw TransferStopped.cancelled
                    } catch {
                        if isStorageUnavailable(error) { throw error }
                        throw CommanderError.message("Ověření kopie selhalo. \(error.localizedDescription)")
                    }
                }
                var published = false
                let incoming = TransferFileIdentity(payload)
                while true {
                    try checkCancellation()
                    try checkDestination()
                    try synchronization?.check(source: source, target: target)
                    if let replacement {
                        if TransferFileIdentity(target) != replacement {
                            guard let next = try availableTarget() else { report.skipped.append(source); break }
                            target = next
                            continue
                        }
                        guard renamex_np(payload.path, target.path, UInt32(RENAME_SWAP)) == 0 else {
                            let code = errno
                            if code == ENOENT {
                                guard let next = try availableTarget() else { report.skipped.append(source); break }
                                target = next
                                continue
                            }
                            throw NSError(domain: NSPOSIXErrorDomain, code: Int(code))
                        }
                        if TransferFileIdentity(payload) != replacement {
                            preserveStaging = true
                            throw CommanderError.message("Cíl se během nahrazení změnil. Předchozí položka zůstala v \(payload.path).")
                        }
                        published = true
                        break
                    }
                    if renamex_np(payload.path, target.path, UInt32(RENAME_EXCL)) == 0 { published = true; break }
                    let code = errno
                    guard code == EEXIST else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(code)) }
                    guard let next = try availableTarget() else { report.skipped.append(source); break }
                    target = next
                }
                if !published { continue }
                // After publication, finish this item even if Stop arrives; never remove a source before its copy exists.
                if kind == .move {
                    try checkDestination()
                    guard let incoming, TransferFileIdentity(target) == incoming else {
                        preserveStaging = replacement != nil
                        let backup = preserveStaging ? " Předchozí položka zůstala v \(payload.path)." : ""
                        throw CommanderError.message("Zveřejněná kopie se změnila. Zdroj zůstal zachovaný.\(backup)")
                    }
                    guard let sourceIdentity, TransferFileIdentity(source) == sourceIdentity else {
                        throw CommanderError.message("Zdroj se během přesunu změnil. Zůstal zachovaný vedle hotové kopie.")
                    }
                    try fm.removeItem(at: source)
                }
                report.completed.append(source)
                status.copiedBytes += max(0, bytes - copiedThisItem)
            } catch is TransferStopped {
                report.cancelled = true
                break
            } catch is TransferDestinationChanged {
                report.failures.append("Cílová složka se změnila nebo odpojila: \(directory.path)")
                report.interrupted = true
                break
            } catch let error as TransferStagingMismatch {
                report.failures.append("\(source.lastPathComponent): \(error.localizedDescription)")
                report.interrupted = true
                break
            } catch {
                report.failures.append("\(source.lastPathComponent): \(error.localizedDescription)")
                if isStorageUnavailable(error) {
                    report.interrupted = true
                    break
                }
            }
        }
        report.cancelled = report.cancelled || cancellation.isCancelled
        status.processedItems = report.cancelled ? report.completed.count + report.skipped.count + report.failures.count : sources.count
        emit()
        return report
    }
}

private func isStorageUnavailable(_ error: Error) -> Bool {
    let failure = error as NSError
    let posix = failure.domain == NSPOSIXErrorDomain ? failure : failure.userInfo[NSUnderlyingErrorKey] as? NSError
    guard let posix, posix.domain == NSPOSIXErrorDomain else { return false }
    return [EIO, ENXIO, ESTALE, ETIMEDOUT, ECONNRESET, ECONNABORTED, ENOTCONN, ENETDOWN, ENETUNREACH, EHOSTDOWN, EHOSTUNREACH]
        .contains { Int($0) == posix.code }
}

private func verifyStagedCopy(_ source: URL, _ staged: URL, isCancelled: @Sendable () -> Bool,
                              progress: (String, Int64, Int64) -> Void) throws {
    if isCancelled() { throw CancellationError() }
    let fm = FileManager.default
    let sourceType = try fm.attributesOfItem(atPath: source.path)[.type] as? FileAttributeType
    let stagedType = try fm.attributesOfItem(atPath: staged.path)[.type] as? FileAttributeType
    guard sourceType == stagedType else { throw CommanderError.message("Kopie má jiný typ než zdroj.") }
    switch sourceType {
    case .typeDirectory:
        let comparison = try FolderComparison.read(left: source, right: staged, showHidden: true, mode: .contents,
                                                    includeSubfolders: true, isCancelled: isCancelled) { value in
            let path = value.currentName.isEmpty ? source.path : source.appendingPathComponent(value.currentName).path
            progress(path, value.bytesCompared, value.fileBytes)
        }
        if let row = comparison.rows.first(where: { row in
            row.status != .sameContent && row.status != .sameMetadata && row.status != .scannedFolder
        }) {
            throw CommanderError.message("\(row.relativePath): \(row.readError ?? "Obsah nebo struktura kopie se liší od zdroje.")")
        }
    case .typeRegular:
        let matches = try RegularFile.contentsMatch(source, staged, isCancelled: isCancelled) { compared, total in
            progress(source.path, compared, total)
        }
        guard matches else { throw CommanderError.message("Obsah kopie se liší od zdroje.") }
    case .typeSymbolicLink:
        let original = try fm.destinationOfSymbolicLink(atPath: source.path)
        let copied = try fm.destinationOfSymbolicLink(atPath: staged.path)
        guard original.utf8.elementsEqual(copied.utf8) else {
            throw CommanderError.message("Cíl zkopírovaného odkazu se liší od zdroje.")
        }
    default:
        throw CommanderError.message("Tento typ souboru nelze ověřit.")
    }
}

private func removeTransferStaging(_ root: URL) throws {
    let fm = FileManager()
    do { try fm.removeItem(at: root); return } catch { }
    var pending = [root]
    while let item = pending.popLast() {
        let attributes = try fm.attributesOfItem(atPath: item.path)
        if attributes[.type] as? FileAttributeType == .typeDirectory {
            let permissions = (attributes[.posixPermissions] as? NSNumber)?.intValue ?? 0
            try fm.setAttributes([.posixPermissions: permissions | 0o700], ofItemAtPath: item.path)
            pending += try fm.contentsOfDirectory(at: item, includingPropertiesForKeys: nil)
        }
    }
    try fm.removeItem(at: root)
}
