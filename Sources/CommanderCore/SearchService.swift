import Foundation

public struct SearchReport: Sendable {
    public let matches: [FileEntry]
    public let skippedDirectories: Int
    public let reachedLimit: Bool
}

public enum SearchService {
    public static func search(in root: URL, query: String, showHidden: Bool, limit: Int = 2000) throws -> SearchReport {
        guard !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return SearchReport(matches: [], skippedDirectories: 0, reachedLimit: false)
        }
        var matches: [FileEntry] = []
        var skipped = 0
        var options: FileManager.DirectoryEnumerationOptions = [.skipsPackageDescendants]
        if !showHidden { options.insert(.skipsHiddenFiles) }
        guard let enumerator = FileManager.default.enumerator(
            at: root, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey],
            options: options, errorHandler: { _, _ in skipped += 1; return true }
        ) else { throw CommanderError.message("Složku nelze prohledat: \(root.path)") }
        while let url = enumerator.nextObject() as? URL {
            try Task.checkCancellation()
            guard url.lastPathComponent.localizedStandardContains(query) else { continue }
            do { matches.append(try FileEntry(url: url)) }
            catch { skipped += 1 }
            if matches.count >= limit { return SearchReport(matches: matches, skippedDirectories: skipped, reachedLimit: true) }
        }
        return SearchReport(matches: matches, skippedDirectories: skipped, reachedLimit: false)
    }
}
