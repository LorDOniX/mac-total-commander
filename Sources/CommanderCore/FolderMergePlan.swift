import Darwin
import Foundation

/// A copy plan for branches present on both sides. Unmatched branches are
/// copied whole by the normal transfer engine.
public struct FolderMergePlan: Sendable {
    public struct Destination: Codable, Sendable {
        public let url: URL
        private let device: dev_t
        private let inode: ino_t

        init(_ url: URL) throws {
            let attributes = try Self.directoryIdentity(url)
            self.url = url
            device = attributes.st_dev
            inode = attributes.st_ino
        }

        public func validate() throws {
            let current = try Self.directoryIdentity(url)
            guard current.st_dev == device, current.st_ino == inode else {
                throw CommanderError.message("Cílová složka slučování se změnila: \(url.path)")
            }
        }

        func contains(_ directory: URL) -> Bool {
            var ancestor = directory
            while true {
                if let info = try? Self.directoryIdentity(ancestor), info.st_dev == device, info.st_ino == inode { return true }
                if ancestor.path == "/" { return false }
                ancestor.deleteLastPathComponent()
            }
        }

        private static func directoryIdentity(_ url: URL) throws -> stat {
            var value = stat()
            guard url.isFileURL, lstat(url.path, &value) == 0,
                  value.st_mode & S_IFMT == S_IFDIR else {
                throw CommanderError.message("Složka slučování není dostupná: \(url.path)")
            }
            return value
        }
    }

    public struct Batch: Sendable {
        public let destination: Destination
        public let sources: [URL]
    }

    public struct Row: Identifiable, Sendable {
        public let source: URL
        public let relativePath: String
        public let kind: Kind
        public var id: URL { source }

        public enum Kind: String, Sendable {
            case copy = "Přidat"
            case conflict = "Kolize"
            case merge = "Sloučit obsah složky"
        }
    }

    public let batches: [Batch]
    public let rows: [Row]

    public static func read(source: URL, target: URL) throws -> Self {
        // Resolve ancestors but keep the final component so directory links
        // cannot be treated as destinations during a merge.
        func canonical(_ url: URL) -> URL {
            url.deletingLastPathComponent().resolvingSymlinksInPath()
                .appendingPathComponent(url.lastPathComponent, isDirectory: true).standardizedFileURL
        }
        guard source.isFileURL, target.isFileURL, source.path != "/", target.path != "/" else {
            throw CommanderError.message("Slučování vyžaduje dvě místní složky mimo kořen svazku.")
        }
        let source = canonical(source)
        let target = canonical(target)
        guard !target.path.hasPrefix(source.path + "/"), !source.path.hasPrefix(target.path + "/"),
              source.path != target.path else {
            throw CommanderError.message("Vyberte dvě samostatné složky.")
        }
        let sourceRoot = try Destination(source)
        let targetRoot = try Destination(target)
        guard !sourceRoot.contains(target), !targetRoot.contains(source) else {
            throw CommanderError.message("Složky slučování se překrývají.")
        }
        var pending: [(source: Destination, target: Destination, prefix: String)] = [(sourceRoot, targetRoot, "")]
        var batches: [Batch] = []
        var rows: [Row] = []
        let fm = FileManager()
        while let branch = pending.popLast() {
            try Task.checkCancellation()
            try branch.source.validate()
            try branch.target.validate()
            let children = try fm.contentsOfDirectory(at: branch.source.url, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
            var sources: [URL] = []
            for child in children {
                try Task.checkCancellation()
                let path = branch.prefix + child.lastPathComponent
                let other = branch.target.url.appendingPathComponent(child.lastPathComponent)
                var existing = stat()
                let found = lstat(other.path, &existing) == 0
                if !found, errno != ENOENT { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
                let values = try child.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                let kind: Row.Kind
                if found, existing.st_mode & S_IFMT == S_IFDIR, values.isDirectory == true, values.isSymbolicLink == false {
                    pending.append((try Destination(child), try Destination(other), path + "/"))
                    kind = .merge
                } else {
                    sources.append(child)
                    kind = found ? .conflict : .copy
                }
                rows.append(Row(source: child, relativePath: path, kind: kind))
            }
            if !sources.isEmpty { batches.append(Batch(destination: branch.target, sources: sources)) }
        }
        return Self(batches: batches, rows: rows)
    }
}
