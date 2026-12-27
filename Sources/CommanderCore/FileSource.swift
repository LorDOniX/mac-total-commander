import Foundation

/// Read interface for the virtual contents shown by a file browser.
public protocol FileSource: Sendable {
    func entries(in directory: URL, showHidden: Bool) throws -> [FileEntry]
}

public struct LocalFileSource: FileSource {
    public init() {}
    public func entries(in directory: URL, showHidden: Bool) throws -> [FileEntry] {
        try DirectoryReader.read(directory, showHidden: showHidden)
    }
}

extension RemoteSession: FileSource {
    public func entries(in directory: URL, showHidden: Bool) throws -> [FileEntry] {
        guard directory.scheme == "commander-remote", directory.host == url("/").host else {
            throw CommanderError.message("Tato složka nepatří k připojenému zdroji.")
        }
        return try list(directory.path).filter { showHidden || !$0.name.hasPrefix(".") }.map {
            try FileEntry(session: self, directory: directory.path, item: $0)
        }
    }
}

public struct ArchiveFileSource: FileSource {
    public let root: URL
    private let index: [String: [FileEntry]]

    public init(members: [ArchiveMember]) throws {
        let host = UUID().uuidString.lowercased()
        root = Self.location(host: host, path: "/")
        var entries: [String: [String: FileEntry]] = [:]
        var count = 0
        for member in members {
            try Task.checkCancellation()
            let parts = member.path.split(separator: "/").map(String.init)
            var parent = "/"
            for (depth, name) in parts.enumerated() {
                let path = (parent == "/" ? "" : parent) + "/" + name
                let directory = depth < parts.count - 1 || member.isDirectory
                if entries[parent]?[name] == nil {
                    count += 1
                    if count > 250_000 { throw CommanderError.message("Virtuální strom archivu je příliš velký.") }
                }
                if entries[parent]?[name]?.isDirectory != true {
                    entries[parent, default: [:]][name] = FileEntry(archiveURL: Self.location(host: host, path: path),
                                                                    name: name, directory: directory,
                                                                    size: directory ? 0 : member.size ?? -1, modified: member.modified)
                }
                parent = path
            }
        }
        index = entries.mapValues { DirectoryReader.sorted(Array($0.values), by: .name, ascending: true) }
    }

    public func entries(in directory: URL, showHidden: Bool) throws -> [FileEntry] {
        guard directory.scheme == root.scheme, directory.host == root.host else {
            throw CommanderError.message("Tato složka nepatří k archivu.")
        }
        let entries = index[directory.path] ?? []
        return showHidden ? entries : entries.filter { !$0.name.hasPrefix(".") }
    }

    /// Entries of a folder given by its path inside the archive.
    func entries(at path: String) throws -> [FileEntry] {
        if let entries = index[path] { return entries }
        let name = (path as NSString).lastPathComponent
        guard path == "/" || index[RemotePath.parent(path)]?.contains(where: { $0.name == name && $0.isDirectory }) == true else {
            throw CommanderError.message("Složka v archivu neexistuje: \(path)")
        }
        return []
    }

    private static func location(host: String, path: String) -> URL {
        var value = URLComponents()
        value.scheme = "commander-archive"
        value.host = host
        value.path = path
        return value.url!
    }
}
