import Foundation

public struct SearchReport: Sendable {
    public struct TextMatch: Sendable {
        public let line: Int
        public let snippet: String
    }

    public let matches: [FileEntry]
    public let skippedDirectories: Int
    public let reachedLimit: Bool
    public fileprivate(set) var textMatches: [URL: TextMatch] = [:]
    public fileprivate(set) var skippedContents = 0
}

public struct SearchCriteria: Sendable {
    public enum NameMode: String, CaseIterable, Sendable { case contains, mask }
    public enum Kind: String, CaseIterable, Sendable { case any, files, directories, links }

    public var name: String
    public var nameMode: NameMode = .contains
    public var kind: Kind = .any
    public var minimumBytes: Int64?
    public var maximumBytes: Int64?
    public var modifiedOnOrAfter: Date?
    public var modifiedBefore: Date?
    public var content = ""
    public var contentCaseSensitive = false

    public init(name: String = "") { self.name = name }

    fileprivate var hasName: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public var hasFilters: Bool {
        kind != .any || minimumBytes != nil || maximumBytes != nil || modifiedOnOrAfter != nil || modifiedBefore != nil || !content.isEmpty
    }

    fileprivate func validate() throws {
        if let minimumBytes, minimumBytes < 0 { throw CommanderError.message("Velikost musí být nezáporná.") }
        if let maximumBytes, maximumBytes < (minimumBytes ?? 0) {
            throw CommanderError.message("Maximální velikost musí být alespoň rovna minimální.")
        }
        if (minimumBytes != nil || maximumBytes != nil), kind == .directories || kind == .links {
            throw CommanderError.message("Rozsah velikosti lze použít jen pro soubory.")
        }
        if let modifiedOnOrAfter, let modifiedBefore, modifiedOnOrAfter >= modifiedBefore {
            throw CommanderError.message("Datum Od musí předcházet datu Do nebo s ním být shodné.")
        }
        if !content.isEmpty, kind == .directories || kind == .links {
            throw CommanderError.message("Obsah lze prohledávat jen v běžných souborech.")
        }
        if content.contains(where: \.isNewline) {
            throw CommanderError.message("Text hledaný v obsahu zadejte na jeden řádek.")
        }
    }

    fileprivate func matches(_ values: URLResourceValues) -> Bool {
        let isLink = values.isSymbolicLink == true
        let isFile = values.isRegularFile == true && !isLink
        if !content.isEmpty && !isFile { return false }
        switch kind {
        case .any: break
        case .files: guard isFile else { return false }
        case .directories: guard values.isDirectory == true && !isLink else { return false }
        case .links: guard isLink else { return false }
        }
        if minimumBytes != nil || maximumBytes != nil {
            guard isFile, let size = values.fileSize,
                  Int64(size) >= (minimumBytes ?? 0), Int64(size) <= (maximumBytes ?? Int64.max) else { return false }
        }
        if let modifiedOnOrAfter {
            guard let date = values.contentModificationDate, date >= modifiedOnOrAfter else { return false }
        }
        if let modifiedBefore {
            guard let date = values.contentModificationDate, date < modifiedBefore else { return false }
        }
        return true
    }
}

public enum SearchService {
    public static let maxContentBytes = 8 * 1024 * 1024
    public static func search(in root: URL, query: String, showHidden: Bool, limit: Int = 2000) throws -> SearchReport {
        try search(in: root, criteria: SearchCriteria(name: query), showHidden: showHidden, limit: limit)
    }

    public static func search(in root: URL, criteria: SearchCriteria, showHidden: Bool, limit: Int = 2000) throws -> SearchReport {
        try criteria.validate()
        let hasName = criteria.hasName
        let hasFilters = criteria.hasFilters
        guard limit > 0, hasName || hasFilters else {
            return SearchReport(matches: [], skippedDirectories: 0, reachedLimit: false)
        }
        try Task.checkCancellation()
        let mask = hasName && criteria.nameMode == .mask ? try FileNamePattern(criteria.name) : nil
        var matches: [FileEntry] = []
        var textMatches: [URL: SearchReport.TextMatch] = [:]
        var skippedContents = 0
        var skipped = 0
        var options: FileManager.DirectoryEnumerationOptions = [.skipsPackageDescendants]
        if !showHidden { options.insert(.skipsHiddenFiles) }
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey]
        guard let enumerator = FileManager.default.enumerator(
            at: root, includingPropertiesForKeys: Array(keys),
            options: options, errorHandler: { _, _ in skipped += 1; return true }
        ) else { throw CommanderError.message("Složku nelze prohledat: \(root.path)") }
        while let url = enumerator.nextObject() as? URL {
            try Task.checkCancellation()
            if hasName {
                let name = url.lastPathComponent
                guard mask?.matches(name) ?? name.localizedStandardContains(criteria.name) else { continue }
            }
            do {
                if hasFilters, try !criteria.matches(url.resourceValues(forKeys: keys)) { continue }
                if criteria.content.isEmpty {
                    matches.append(try FileEntry(url: url))
                } else {
                    guard let text = try textContents(url) else { skippedContents += 1; continue }
                    guard let match = try firstMatch(in: text, criteria: criteria) else { continue }
                    let entry = try FileEntry(url: url)
                    matches.append(entry)
                    textMatches[entry.url] = match
                }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                skipped += 1
            }
            if matches.count >= limit { break }
        }
        try Task.checkCancellation()
        return SearchReport(matches: matches, skippedDirectories: skipped, reachedLimit: matches.count >= limit,
                            textMatches: textMatches, skippedContents: skippedContents)
    }

    private static func textContents(_ url: URL) throws -> String? {
        let (handle, initial) = try RegularFile.open(url)
        defer { try? handle.close() }
        guard initial.st_size <= maxContentBytes,
              let data = try RegularFile.readToLimit(handle, limit: maxContentBytes) else { return nil }
        try RegularFile.checkUnchanged(url, descriptor: handle.fileDescriptor, initial: initial)
        guard data.allSatisfy({ $0 == 9 || $0 == 10 || $0 == 13 || ($0 >= 32 && $0 != 127) }) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private static func firstMatch(in text: String, criteria: SearchCriteria) throws -> SearchReport.TextMatch? {
        let options: String.CompareOptions = criteria.contentCaseSensitive ? [] : [.caseInsensitive]
        var number = 0
        var match: SearchReport.TextMatch?
        text.enumerateLines { line, stop in
            if Task.isCancelled { stop = true; return }
            number += 1
            guard let hit = line.range(of: criteria.content, options: options) else { return }
            let start = line.index(hit.lowerBound, offsetBy: -48, limitedBy: line.startIndex) ?? line.startIndex
            let end = line.index(start, offsetBy: 144, limitedBy: line.endIndex) ?? line.endIndex
            let snippet = (start == line.startIndex ? "" : "…") + line[start..<end] + (end == line.endIndex ? "" : "…")
            match = SearchReport.TextMatch(line: number, snippet: snippet)
            stop = true
        }
        try Task.checkCancellation()
        return match
    }
}
