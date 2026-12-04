import CryptoKit
import Darwin
import Foundation

public enum ChecksumAlgorithm: String, CaseIterable, Sendable {
    case sha256, sha512
    public var title: String { self == .sha256 ? "SHA-256" : "SHA-512" }
    public var hexLength: Int { self == .sha256 ? 64 : 128 }
    public var manifestName: String { self == .sha256 ? "SHA256SUMS" : "SHA512SUMS" }

    public func normalizedHash(_ text: String) -> String? {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard value.utf8.count == hexLength,
              value.utf8.allSatisfy({ (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0) }) else { return nil }
        return value.lowercased()
    }
}

public final class ChecksumCancellation: @unchecked Sendable {
    private let lock = NSLock()
    private var stopped = false
    public init() {}
    public func cancel() { lock.withLock { stopped = true } }
    public var isCancelled: Bool { lock.withLock { stopped } }
}

public struct ChecksumProgress: Sendable {
    public var currentPath = ""
    public var bytesRead: Int64 = 0
    public var totalBytes: Int64 = 0
    public var processedFiles = 0
    public var totalFiles = 0
    public init() {}
}

public struct ChecksumResult: Sendable {
    public let url: URL
    public let digest: String?
    public let error: String?
}

public struct ChecksumReport: Sendable {
    public let algorithm: ChecksumAlgorithm
    public private(set) var results: [ChecksumResult] = []
    public fileprivate(set) var cancelled = false
    public fileprivate(set) var totalFiles = 0
    public var complete: Bool {
        !cancelled && totalFiles > 0 && results.count == totalFiles && results.allSatisfy { $0.digest != nil && $0.error == nil }
    }
    public init(algorithm: ChecksumAlgorithm) { self.algorithm = algorithm }
    fileprivate mutating func append(_ result: ChecksumResult) { results.append(result) }

    /// shasum-compatible manifest with absolute paths and its newline/backslash escaping.
    public func manifest() throws -> String {
        guard complete else { throw CommanderError.message("Export vyžaduje dokončený výpočet bez chyb.") }
        return results.map { result in
            let path = result.url.path
            let escaped = path.contains("\n") || path.contains("\\")
            let name = path.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\n", with: "\\n")
            return (escaped ? "\\" : "") + result.digest! + "  " + name + "\n"
        }.joined()
    }
}

public enum ChecksumService {
    public static func calculate(_ urls: [URL], algorithm: ChecksumAlgorithm,
                                 cancellation: ChecksumCancellation = ChecksumCancellation(),
                                 progress: @Sendable (ChecksumProgress) -> Void = { _ in }) -> ChecksumReport {
        var seen = Set<Data>()
        let sources = urls.filter { seen.insert(Data($0.path.utf8)).inserted }
        var report = ChecksumReport(algorithm: algorithm)
        report.totalFiles = sources.count
        var value = ChecksumProgress()
        value.totalFiles = sources.count
        for url in sources {
            if cancellation.isCancelled { break }
            var info = stat()
            if RegularFile.validURL(url), lstat(url.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG {
                let sum = value.totalBytes.addingReportingOverflow(max(0, info.st_size))
                value.totalBytes = sum.overflow ? Int64.max : sum.partialValue
            }
        }
        for url in sources {
            if cancellation.isCancelled { break }
            value.currentPath = url.path
            progress(value)
            do {
                let digest: String
                switch algorithm {
                case .sha256: digest = try hash(url, using: SHA256.self, cancellation: cancellation, value: &value, progress: progress)
                case .sha512: digest = try hash(url, using: SHA512.self, cancellation: cancellation, value: &value, progress: progress)
                }
                if cancellation.isCancelled { break }
                report.append(ChecksumResult(url: url, digest: digest, error: nil))
            } catch {
                if cancellation.isCancelled { break }
                report.append(ChecksumResult(url: url, digest: nil, error: error.localizedDescription))
            }
            value.processedFiles += 1
            progress(value)
        }
        report.cancelled = cancellation.isCancelled
        return report
    }

    /// Publishes a new manifest atomically, never replacing an existing file or link.
    public static func export(_ report: ChecksumReport, to destination: URL) throws {
        let payload = try Data(report.manifest().utf8)
        guard RegularFile.validURL(destination) else { throw CommanderError.message("Cíl musí být místní soubor.") }
        let staging = destination.deletingLastPathComponent().appendingPathComponent(".commander-checksum-\(UUID().uuidString)", isDirectory: true)
        let fm = FileManager.default
        try fm.createDirectory(at: staging, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: staging) }
        let file = staging.appendingPathComponent("manifest")
        try payload.write(to: file, options: .withoutOverwriting)
        guard renamex_np(file.path, destination.path, UInt32(RENAME_EXCL)) == 0 else {
            if errno == EEXIST { throw CommanderError.message("Cílový soubor již existuje. Zvolte nový název.") }
            throw posixError()
        }
    }

    private static func hash<H: HashFunction>(_ url: URL, using: H.Type, cancellation: ChecksumCancellation,
                                             value: inout ChecksumProgress,
                                             progress: @Sendable (ChecksumProgress) -> Void) throws -> String {
        let (handle, initial) = try RegularFile.open(url)
        defer { try? handle.close() }
        var hasher = H()
        var remaining = initial.st_size
        while remaining > 0 {
            if cancellation.isCancelled { throw CancellationError() }
            guard let data = try handle.read(upToCount: Int(min(remaining, 1_048_576))), !data.isEmpty else { throw RegularFile.changedError() }
            hasher.update(data: data)
            remaining -= Int64(data.count)
            let sum = value.bytesRead.addingReportingOverflow(Int64(data.count))
            value.bytesRead = sum.overflow ? Int64.max : sum.partialValue
            progress(value)
        }
        if cancellation.isCancelled { throw CancellationError() }
        try RegularFile.checkUnchanged(url, descriptor: handle.fileDescriptor, initial: initial)
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private static func posixError() -> NSError { NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
}
