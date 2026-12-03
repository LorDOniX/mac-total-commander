import Foundation

public final class DirectorySizeCancellation: @unchecked Sendable {
    private let lock = NSLock()
    private var stopped = false
    public init() {}
    public func cancel() { lock.withLock { stopped = true } }
    public var isCancelled: Bool { lock.withLock { stopped } }
}

public struct DirectorySizeReport: Sendable {
    public var logicalBytes: Int64 = 0
    public var files = 0
    public var directories = 0
    public var symbolicLinks = 0
    public var otherItems = 0
    public var skippedVolumes = 0
    public var unreadableItems = 0
    public var errors: [String] = []
    public var currentPath = ""
    public var cancelled = false
    public var incomplete: Bool { cancelled || unreadableItems > 0 || skippedVolumes > 0 || otherItems > 0 }
    public init() {}
}

public enum DirectorySizeService {
    /// Logical regular-file lengths, including hidden files and package contents.
    /// Links are counted without following them; nested mount points are excluded.
    /// Hard links count once per directory entry, rather than as allocated disk space.
    public static func measure(
        _ roots: [URL], cancellation: DirectorySizeCancellation = DirectorySizeCancellation(),
        progress: @escaping @Sendable (DirectorySizeReport) -> Void = { _ in }
    ) -> DirectorySizeReport {
        let fm = FileManager()
        var report = DirectorySizeReport()
        func record(_ error: Error, at url: URL) {
            report.unreadableItems += 1
            if report.errors.count < 20 { report.errors.append("\(url.path): \(error.localizedDescription)") }
        }
        // Avoid counting overlapping roots twice, while keeping a selected symlink as a link.
        var accepted: [(url: URL, path: String, directory: Bool, device: UInt64?)] = []
        let ordered = roots.sorted { $0.path.count < $1.path.count }
        for root in ordered {
            if cancellation.isCancelled { break }
            let url = root.standardizedFileURL
            let path = url.deletingLastPathComponent().resolvingSymlinksInPath()
                .appendingPathComponent(url.lastPathComponent).path
            let attributes = try? fm.attributesOfItem(atPath: url.path)
            let type = attributes?[.type] as? FileAttributeType
            let device = (attributes?[.systemNumber] as? NSNumber)?.uint64Value
            if accepted.contains(where: {
                $0.path == path || ($0.directory && $0.device != nil && $0.device == device &&
                    path.hasPrefix($0.path == "/" ? "/" : $0.path + "/"))
            }) { continue }
            accepted.append((url, path, type == .typeDirectory, device))
        }
        for root in accepted {
            if cancellation.isCancelled { break }
            var pending = [root.url]
            let rootDevice = root.device
            while let url = pending.popLast() {
                if cancellation.isCancelled { break }
                report.currentPath = url.path
                do {
                    let attributes = try fm.attributesOfItem(atPath: url.path)
                    switch attributes[.type] as? FileAttributeType {
                    case .typeDirectory:
                        let device = (attributes[.systemNumber] as? NSNumber)?.uint64Value
                        if let rootDevice, let device, rootDevice != device {
                            report.skippedVolumes += 1
                        } else {
                            report.directories += 1
                            // No skip-hidden or skip-package options: this is a full logical size.
                            do { pending += try fm.contentsOfDirectory(at: url, includingPropertiesForKeys: nil) }
                            catch { record(error, at: url) }
                        }
                    case .typeRegular:
                        report.files += 1
                        let bytes = (attributes[.size] as? NSNumber)?.int64Value ?? 0
                        let sum = report.logicalBytes.addingReportingOverflow(max(0, bytes))
                        if sum.overflow { record(CommanderError.message("Součet velikostí překročil podporovaný rozsah."), at: url) }
                        else { report.logicalBytes = sum.partialValue }
                    case .typeSymbolicLink: report.symbolicLinks += 1
                    default: report.otherItems += 1
                    }
                } catch { record(error, at: url) }
                progress(report)
            }
        }
        report.cancelled = cancellation.isCancelled
        progress(report)
        return report
    }
}
