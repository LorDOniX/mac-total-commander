import Foundation

public struct FolderComparison: Sendable {
    public enum Mode: Sendable {
        case metadata, contents
    }

    public struct Progress: Sendable {
        public fileprivate(set) var scannedFolders = 0
        public fileprivate(set) var completedPairs = 0
        public fileprivate(set) var totalPairs = 0
        public fileprivate(set) var currentName = ""
        public fileprivate(set) var bytesCompared: Int64 = 0
        public fileprivate(set) var fileBytes: Int64 = 0

        public init() {}
    }

    public struct Item: Sendable {
        public enum Kind: Sendable {
            case file(size: Int64, modified: Date)
            case directory
            case link(target: String)
            case special(FileAttributeType)
            case unreadable(String)
        }

        public let url: URL
        public let kind: Kind
    }

    public struct Row: Identifiable, Sendable {
        public enum Status: Equatable, Sendable {
            case onlyLeft, onlyRight, differentType
            case differentFile(size: Bool, date: Bool)
            case sameContent, differentContent
            case differentLink, sameMetadata, subfolders, scannedFolder, unchecked, readError

            public var isDifference: Bool {
                switch self {
                case .onlyLeft, .onlyRight, .differentType, .differentFile, .differentContent, .differentLink: true
                case .sameMetadata, .sameContent, .subfolders, .scannedFolder, .unchecked, .readError: false
                }
            }
        }

        public let id: Data
        public let name: String
        public let left: Item?
        public let right: Item?
        public fileprivate(set) var status: Status
        public fileprivate(set) var readError: String? = nil
        public var relativePath: String { String(decoding: id, as: UTF8.self) }
        public var topLevelName: Data { Data(id.prefix { $0 != 47 }) }

        public var filePair: (left: URL, right: URL)? {
            guard let left, let right, case .file = left.kind, case .file = right.kind else { return nil }
            return (left.url, right.url)
        }
    }

    public let rows: [Row]

    public static func read(left: URL, right: URL, showHidden: Bool, mode: Mode = .metadata, includeSubfolders: Bool = false,
                            isCancelled: @Sendable () -> Bool = { Task.isCancelled },
                            progress: (Progress) -> Void = { _ in }) throws -> Self {
        var value = Progress()
        var rows: [Row] = []
        var pending: [(left: URL, right: URL, rowIndex: Int?)] = [(left, right, nil)]
        while let branch = pending.popLast() {
            if isCancelled() { throw CancellationError() }
            let parentPath = branch.rowIndex.map { rows[$0].relativePath }
            value.currentName = parentPath ?? ""
            progress(value)

            let lhs: [Data: Item]
            let rhs: [Data: Item]
            do {
                lhs = try readItems(in: branch.left, showHidden: showHidden, nested: branch.rowIndex != nil, isCancelled: isCancelled)
                rhs = try readItems(in: branch.right, showHidden: showHidden, nested: branch.rowIndex != nil, isCancelled: isCancelled)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                guard let index = branch.rowIndex else { throw error }
                rows[index].status = .readError
                rows[index].readError = error.localizedDescription
                continue
            }

            value.scannedFolders += 1
            if let index = branch.rowIndex { rows[index].status = .scannedFolder }
            let keys = Set(lhs.keys).union(rhs.keys)
            for key in keys {
                if isCancelled() { throw CancellationError() }
                let a = lhs[key]
                let b = rhs[key]
                let name = String(decoding: key, as: UTF8.self)
                let path = parentPath.map { $0 + "/" + name } ?? name
                let status = compare(a?.kind, b?.kind)
                if includeSubfolders, status == .subfolders, let a, let b {
                    pending.append((a.url, b.url, rows.count))
                }
                rows.append(Row(id: Data(path.utf8), name: name, left: a, right: b, status: status))
            }
        }
        if isCancelled() { throw CancellationError() }
        rows.sort { a, b in
            let result = a.relativePath.localizedStandardCompare(b.relativePath)
            return result == .orderedSame ? a.id.lexicographicallyPrecedes(b.id) : result == .orderedAscending
        }
        if mode == .contents {
            value.totalPairs = rows.count { $0.filePair != nil }
            for index in rows.indices {
                if isCancelled() { throw CancellationError() }
                guard let (leftFile, rightFile) = rows[index].filePair else { continue }
                value.currentName = rows[index].relativePath
                value.bytesCompared = 0
                value.fileBytes = 0
                progress(value)
                do {
                    let match = try RegularFile.contentsMatch(leftFile, rightFile, isCancelled: isCancelled) { bytes, total in
                        value.bytesCompared = bytes
                        value.fileBytes = total
                        progress(value)
                    }
                    rows[index].status = match ? .sameContent : .differentContent
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    rows[index].status = .readError
                    rows[index].readError = error.localizedDescription
                }
                value.completedPairs += 1
            }
        }
        if isCancelled() { throw CancellationError() }
        return Self(rows: rows)
    }

    private static func readItems(in directory: URL, showHidden: Bool, nested: Bool,
                                  isCancelled: @Sendable () -> Bool) throws -> [Data: Item] {
        if isCancelled() { throw CancellationError() }
        let fm = FileManager.default
        let urls: [URL]
        do {
            if nested, try fm.attributesOfItem(atPath: directory.path)[.type] as? FileAttributeType != .typeDirectory {
                throw CommanderError.message("Položka už není složka.")
            }
            urls = try fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil,
                                              options: showHidden ? [] : [.skipsHiddenFiles])
        } catch {
            throw CommanderError.message("Složku \(directory.path) nelze načíst. \(error.localizedDescription)")
        }
        var result: [Data: Item] = [:]
        for url in urls {
            if isCancelled() { throw CancellationError() }
            let kind: Item.Kind
            do {
                let info = try fm.attributesOfItem(atPath: url.path)
                switch info[.type] as? FileAttributeType {
                case .typeDirectory: kind = .directory
                case .typeSymbolicLink: kind = .link(target: try fm.destinationOfSymbolicLink(atPath: url.path))
                case .typeRegular:
                    if let size = info[.size] as? NSNumber, let date = info[.modificationDate] as? Date {
                        kind = .file(size: size.int64Value, modified: date)
                    } else {
                        kind = .unreadable("Chybí velikost nebo čas změny.")
                    }
                case let type?: kind = .special(type)
                case nil: kind = .unreadable("Typ položky se nepodařilo zjistit.")
                }
            } catch {
                kind = .unreadable(error.localizedDescription)
            }
            result[Data(url.lastPathComponent.utf8)] = Item(url: url, kind: kind)
        }
        return result
    }

    private static func compare(_ left: Item.Kind?, _ right: Item.Kind?) -> Row.Status {
        switch (left, right) {
        case (.unreadable?, _), (_, .unreadable?): return .readError
        case (nil, _): return .onlyRight
        case (_, nil): return .onlyLeft
        case (.directory?, .directory?): return .subfolders
        case (.link(let a)?, .link(let b)?):
            return a.utf8.elementsEqual(b.utf8) ? .sameMetadata : .differentLink
        case (.file(let a, let timeA)?, .file(let b, let timeB)?):
            return a == b && timeA == timeB ? .sameMetadata : .differentFile(size: a != b, date: timeA != timeB)
        case (.special(let a)?, .special(let b)?): return a == b ? .unchecked : .differentType
        default: return .differentType
        }
    }
}
