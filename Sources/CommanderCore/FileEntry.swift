import Foundation

public struct FileEntry: Identifiable, Hashable, Sendable {
    public var id: URL { url }
    public let url: URL
    public let name: String
    public let isDirectory: Bool
    public let isSymbolicLink: Bool
    public let size: Int64
    public let modified: Date
    public let ownerPermissions: String
    public let owner: String?
    public let group: String?
    public let availability: CloudFiles.Availability
    public var fileExtension: String { url.pathExtension.lowercased() }
    /// Folders and names such as .gitignore stay whole.
    public var nameParts: (stem: String, suffix: String) {
        guard !isDirectory, let period = name.lastIndex(of: "."), period > name.startIndex,
              name.index(after: period) < name.endIndex else { return (name, "") }
        return (String(name[..<period]), String(name[name.index(after: period)...]))
    }

    init(archiveURL: URL, name: String, directory: Bool, size: Int64, modified: Date?) {
        url = archiveURL
        self.name = name
        isDirectory = directory
        isSymbolicLink = false
        self.size = size
        self.modified = modified ?? .distantPast
        ownerPermissions = "—"
        owner = nil
        group = nil
        availability = .local
    }

    public init(session: RemoteSession, directory: String, item: RemoteItem) throws {
        url = session.url(try RemotePath.child(directory, item.name))
        name = item.name
        isDirectory = item.kind == .directory
        isSymbolicLink = item.kind == .link
        size = item.size
        modified = item.modified
        ownerPermissions = item.permissions
        owner = item.owner
        group = item.group
        availability = .local
    }

    public init(url: URL) throws {
        let values = try url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey])
        self.url = url
        availability = CloudFiles.availability(url)
        name = url.lastPathComponent
        isDirectory = values.isDirectory ?? false
        isSymbolicLink = values.isSymbolicLink ?? false
        size = Int64(values.fileSize ?? 0)
        modified = values.contentModificationDate ?? .distantPast
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        owner = attributes?[.ownerAccountName] as? String ?? (attributes?[.ownerAccountID] as? NSNumber)?.stringValue
        group = attributes?[.groupOwnerAccountName] as? String ?? (attributes?[.groupOwnerAccountID] as? NSNumber)?.stringValue
        if let mode = attributes?[.posixPermissions] as? NSNumber {
            let bits = mode.intValue
            ownerPermissions = (isSymbolicLink ? "l" : (isDirectory ? "d" : "-")) +
                (bits & 0o400 != 0 ? "r" : "-") + (bits & 0o200 != 0 ? "w" : "-") + (bits & 0o100 != 0 ? "x" : "-")
        } else { ownerPermissions = "—" }
    }
}

public enum SortField: String, CaseIterable, Codable, Sendable {
    case name, size, modified, fileExtension, permissions, owner, group
    public var title: String {
        switch self {
        case .name: "Název"
        case .size: "Velikost"
        case .modified: "Změněno"
        case .fileExtension: "Typ"
        case .permissions: "Práva"
        case .owner: "Vlastník"
        case .group: "Skupina"
        }
    }
}

public enum DirectoryReader {
    public static func readFolders(_ directory: URL, showHidden: Bool) throws -> [URL] {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey]
        let urls = try FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: Array(keys), options: showHidden ? [] : [.skipsHiddenFiles]
        )
        return urls.filter {
            guard let values = try? $0.resourceValues(forKeys: keys) else { return false }
            return values.isDirectory == true && values.isSymbolicLink == false
        }
    }

    public static func read(_ directory: URL, showHidden: Bool) throws -> [FileEntry] {
        let urls = try FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey],
            options: showHidden ? [] : [.skipsHiddenFiles]
        )
        return try urls.map(FileEntry.init)
    }

    public static func sorted(_ entries: [FileEntry], by field: SortField, ascending: Bool, foldersFirst: Bool = true) -> [FileEntry] {
        entries.sorted { lhs, rhs in
            if foldersFirst && lhs.isDirectory != rhs.isDirectory { return lhs.isDirectory }
            // Leading folders keep name order whatever column sorts the files.
            let byName = foldersFirst && lhs.isDirectory && field != .name
            let field = byName ? .name : field
            let ascending = byName || ascending
            let result: ComparisonResult
            switch field {
            case .name: result = lhs.name.localizedStandardCompare(rhs.name)
            case .size: result = lhs.size == rhs.size ? .orderedSame : (lhs.size < rhs.size ? .orderedAscending : .orderedDescending)
            case .modified: result = lhs.modified.compare(rhs.modified)
            case .fileExtension: result = lhs.fileExtension.localizedStandardCompare(rhs.fileExtension)
            case .permissions: result = lhs.ownerPermissions.compare(rhs.ownerPermissions)
            case .owner, .group:
                let first = field == .owner ? lhs.owner : lhs.group
                let second = field == .owner ? rhs.owner : rhs.group
                // Keep unavailable metadata at the end of each folder/file group in either direction.
                if (first == nil) != (second == nil) { return first != nil }
                result = first?.localizedStandardCompare(second ?? "") ?? .orderedSame
            }
            let stable = result == .orderedSame ? lhs.name.localizedStandardCompare(rhs.name) : result
            if stable == .orderedSame {
                let first = ascending ? lhs : rhs
                let second = ascending ? rhs : lhs
                return first.url.path.utf8.lexicographicallyPrecedes(second.url.path.utf8)
            }
            return ascending ? stable == .orderedAscending : stable == .orderedDescending
        }
    }

    public static func isAvailable(_ folder: URL) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDirectory) && isDirectory.boolValue
    }

    public static func directory(at path: String, relativeTo base: URL) throws -> URL {
        let expanded = (path as NSString).expandingTildeInPath
        let url = expanded.hasPrefix("/") ? URL(fileURLWithPath: expanded) : base.appendingPathComponent(expanded)
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw CommanderError.message("Složka neexistuje: \(url.path)")
        }
        return url.standardizedFileURL
    }
}

public enum CommanderError: LocalizedError {
    case message(String)
    public var errorDescription: String? {
        switch self { case .message(let text): text }
    }
}

public enum DisplayFormat {
    public static func size(_ bytes: Int64, exact: Bool) -> String {
        guard bytes >= 0 else { return "—" }
        return exact ? bytes.formatted(.number.locale(Locale(identifier: "cs_CZ"))) + " B" :
            ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    public static func date(_ date: Date, iso: Bool) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "cs_CZ")
        formatter.dateFormat = iso ? "yyyy-MM-dd HH:mm" : "dd. MM. yyyy HH:mm"
        return formatter.string(from: date)
    }
}
