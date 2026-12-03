import Darwin
import Foundation

public enum TransferCollision: Sendable { case fail, skip, keepBoth }

/// Shared with the UI; the filesystem worker polls this during scanning and copying.
public final class TransferCancellation: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    public init() {}
    public func cancel() { lock.withLock { cancelled = true } }
    public var isCancelled: Bool { lock.withLock { cancelled } }
}

public struct TransferProgress: Sendable {
    public var currentPath: String = ""
    public var processedItems = 0
    public var totalItems: Int
    public var copiedBytes: Int64 = 0
    public var totalBytes: Int64 = 0
    public var preparing = true
    public init(totalItems: Int) { self.totalItems = totalItems }
}

private enum TransferStopped: Error { case cancelled }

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
        if cancellation.isCancelled { return COPYFILE_QUIT }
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
        return cancellation.isCancelled ? COPYFILE_QUIT : COPYFILE_CONTINUE
    }
}

private let copyProgressCallback: copyfile_callback_t = { what, stage, state, source, _, opaque in
    guard let opaque else { return COPYFILE_QUIT }
    return Unmanaged<CopyContext>.fromOpaque(opaque).takeUnretainedValue()
        .callback(what: what, stage: stage, state: state, source: source)
}

extension FileOperations {
    /// Each top-level item is published only after a complete copy. Existing targets are never replaced.
    public static func transfer(
        _ sources: [URL], to directory: URL, kind: TransferKind,
        collision: TransferCollision, cancellation: TransferCancellation = TransferCancellation(),
        progress: @escaping @Sendable (TransferProgress) -> Void = { _ in }
    ) -> OperationReport {
        let fm = FileManager()
        var report = OperationReport()
        var status = TransferProgress(totalItems: sources.count)
        // Synchronous callbacks execute only on this worker. UI dispatch and throttling belong to the caller.
        func emit() { progress(status) }
        func checkCancellation() throws {
            if cancellation.isCancelled { throw TransferStopped.cancelled }
        }
        func size(of root: URL) throws -> Int64 {
            var pending = [root]
            var bytes: Int64 = 0
            while let item = pending.popLast() {
                try checkCancellation()
                let attributes = try fm.attributesOfItem(atPath: item.path)
                switch attributes[.type] as? FileAttributeType {
                case .typeDirectory:
                    pending += try fm.contentsOfDirectory(at: item, includingPropertiesForKeys: nil)
                case .typeRegular:
                    bytes += (attributes[.size] as? NSNumber)?.int64Value ?? 0
                case .typeSymbolicLink: break // copy the link, never its destination
                default: throw CommanderError.message("Nepodporovaný typ souboru: \(item.path)")
                }
            }
            return bytes
        }
        var sizes: [Int64?] = []
        emit()
        for source in sources {
            if cancellation.isCancelled { report.cancelled = true; return report }
            status.currentPath = source.path
            emit()
            do {
                let bytes = try size(of: source)
                sizes.append(bytes)
                status.totalBytes += bytes
            } catch is TransferStopped {
                report.cancelled = true
                return report
            } catch {
                sizes.append(nil)
                report.failures.append("\(source.lastPathComponent): \(error.localizedDescription)")
            }
        }
        status.preparing = false
        emit()
        for (index, source) in sources.enumerated() {
            do {
                try checkCancellation()
                status.currentPath = source.path
                status.processedItems = index
                emit()
                guard let bytes = sizes[index] else { continue }
                let attributes = try fm.attributesOfItem(atPath: source.path)
                let isDirectory = attributes[.type] as? FileAttributeType == .typeDirectory
                let sourcePath = source.deletingLastPathComponent().resolvingSymlinksInPath()
                    .appendingPathComponent(source.lastPathComponent).standardizedFileURL.path
                let destinationParent = directory.resolvingSymlinksInPath().standardizedFileURL.path
                let original = directory.appendingPathComponent(source.lastPathComponent)
                let originalPath = original.deletingLastPathComponent().resolvingSymlinksInPath()
                    .appendingPathComponent(original.lastPathComponent).standardizedFileURL.path
                guard !(isDirectory && (destinationParent == sourcePath || destinationParent.hasPrefix(sourcePath + "/"))),
                      sourcePath != originalPath || (kind == .copy && collision == .keepBoth) else {
                    throw CommanderError.message("Nelze kopírovat ani přesouvat položku do sebe nebo její podsložky.")
                }
                var number = 1
                func candidate() -> URL {
                    guard number > 1 else { return original }
                    let ext = isDirectory ? "" : original.pathExtension
                    let base = ext.isEmpty ? original.lastPathComponent : original.deletingPathExtension().lastPathComponent
                    return directory.appendingPathComponent("\(base) (\(number))" + (ext.isEmpty ? "" : ".\(ext)"))
                }
                func availableTarget() throws -> URL? {
                    while exists(candidate()) {
                        try checkCancellation()
                        switch collision {
                        case .fail: throw CommanderError.message("Cíl již existuje: \(candidate().lastPathComponent). Nic nebylo přepsáno.")
                        case .skip: return nil
                        case .keepBoth: number += 1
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
                    while true {
                        try checkCancellation()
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
                let staging = directory.appendingPathComponent(".commander-transfer-\(UUID().uuidString)")
                try fm.createDirectory(at: staging, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
                defer {
                    do { try removeTransferStaging(staging) }
                    catch { report.failures.append("Úklid dočasné kopie \(staging.path): \(error.localizedDescription)") }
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
                if result != 0 || context.failure != nil {
                    throw NSError(domain: NSPOSIXErrorDomain, code: Int(context.failure ?? (copyError == 0 ? EIO : copyError)))
                }
                // Publication is atomic and refuses collisions. Retry keep-both if another process won the name.
                var published = false
                while true {
                    try checkCancellation()
                    if renamex_np(payload.path, target.path, UInt32(RENAME_EXCL)) == 0 { published = true; break }
                    let code = errno
                    guard code == EEXIST else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(code)) }
                    guard let next = try availableTarget() else { report.skipped.append(source); break }
                    target = next
                }
                if !published { continue }
                // After publication, finish this item even if Stop arrives; never remove a source before its copy exists.
                if kind == .move { try fm.removeItem(at: source) }
                report.completed.append(source)
                status.copiedBytes += max(0, bytes - copiedThisItem)
            } catch is TransferStopped {
                report.cancelled = true
                break
            } catch {
                report.failures.append("\(source.lastPathComponent): \(error.localizedDescription)")
            }
        }
        report.cancelled = report.cancelled || cancellation.isCancelled
        status.processedItems = report.cancelled ? report.completed.count + report.skipped.count + report.failures.count : sources.count
        emit()
        return report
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
