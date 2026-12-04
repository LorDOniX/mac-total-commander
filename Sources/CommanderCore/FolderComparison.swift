import Foundation

public struct FolderComparison: Sendable {
    public enum Mode: Sendable {
        case metadata, contents
    }

    public struct Progress: Sendable {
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
            case differentLink, sameMetadata, subfolders, unchecked, readError

            public var isDifference: Bool {
                switch self {
                case .onlyLeft, .onlyRight, .differentType, .differentFile, .differentContent, .differentLink: true
                case .sameMetadata, .sameContent, .subfolders, .unchecked, .readError: false
                }
            }
        }

        public let id: Data
        public let name: String
        public let left: Item?
        public let right: Item?
        public fileprivate(set) var status: Status
        public fileprivate(set) var contentError: String? = nil

        fileprivate var filePair: (URL, URL)? {
            guard let left, let right, case .file = left.kind, case .file = right.kind else { return nil }
            return (left.url, right.url)
        }
    }

    public let rows: [Row]

    public static func read(left: URL, right: URL, showHidden: Bool, mode: Mode = .metadata,
                            isCancelled: @Sendable () -> Bool = { Task.isCancelled },
                            progress: @Sendable (Progress) -> Void = { _ in }) throws -> Self {
        let lhs = try readItems(in: left, showHidden: showHidden, isCancelled: isCancelled)
        let rhs = try readItems(in: right, showHidden: showHidden, isCancelled: isCancelled)
        if isCancelled() { throw CancellationError() }
        let keys = Set(lhs.keys).union(rhs.keys)
        var rows = keys.map { key in
            let a = lhs[key]
            let b = rhs[key]
            return Row(id: key, name: String(decoding: key, as: UTF8.self), left: a, right: b,
                       status: compare(a?.kind, b?.kind))
        }.sorted { a, b in
            let result = a.name.localizedStandardCompare(b.name)
            return result == .orderedSame ? a.id.lexicographicallyPrecedes(b.id) : result == .orderedAscending
        }
        if mode == .contents {
            var value = Progress()
            value.totalPairs = rows.count { $0.filePair != nil }
            for index in rows.indices {
                if isCancelled() { throw CancellationError() }
                guard let (leftFile, rightFile) = rows[index].filePair else { continue }
                value.currentName = rows[index].name
                value.bytesCompared = 0
                value.fileBytes = 0
                progress(value)
                do {
                    let match = try contentsMatch(leftFile, rightFile, isCancelled: isCancelled, progressValue: &value, progress: progress)
                    rows[index].status = match ? .sameContent : .differentContent
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    rows[index].status = .readError
                    rows[index].contentError = error.localizedDescription
                }
                value.completedPairs += 1
            }
        }
        if isCancelled() { throw CancellationError() }
        return Self(rows: rows)
    }

    private static func contentsMatch(_ left: URL, _ right: URL, isCancelled: @Sendable () -> Bool,
                                      progressValue: inout Progress, progress: @Sendable (Progress) -> Void) throws -> Bool {
        if isCancelled() { throw CancellationError() }
        let (leftHandle, leftInfo) = try RegularFile.open(left)
        defer { try? leftHandle.close() }
        let (rightHandle, rightInfo) = try RegularFile.open(right)
        defer { try? rightHandle.close() }
        var match = leftInfo.st_size == rightInfo.st_size
        progressValue.fileBytes = leftInfo.st_size
        while match && progressValue.bytesCompared < leftInfo.st_size {
            if isCancelled() { throw CancellationError() }
            let count = Int(min(1_048_576, leftInfo.st_size - progressValue.bytesCompared))
            let a = try readBlock(leftHandle, count: count, isCancelled: isCancelled)
            let b = try readBlock(rightHandle, count: count, isCancelled: isCancelled)
            match = a == b
            progressValue.bytesCompared += Int64(count)
            progress(progressValue)
        }
        if isCancelled() { throw CancellationError() }
        try RegularFile.checkUnchanged(left, descriptor: leftHandle.fileDescriptor, initial: leftInfo)
        try RegularFile.checkUnchanged(right, descriptor: rightHandle.fileDescriptor, initial: rightInfo)
        return match
    }

    private static func readBlock(_ handle: FileHandle, count: Int, isCancelled: @Sendable () -> Bool) throws -> Data {
        var bytes = Data()
        while bytes.count < count {
            if isCancelled() { throw CancellationError() }
            guard let block = try handle.read(upToCount: count - bytes.count), !block.isEmpty else {
                throw RegularFile.changedError()
            }
            if bytes.isEmpty { bytes = block } else { bytes.append(block) }
        }
        return bytes
    }

    private static func readItems(in directory: URL, showHidden: Bool, isCancelled: @Sendable () -> Bool) throws -> [Data: Item] {
        if isCancelled() { throw CancellationError() }
        let fm = FileManager.default
        let urls: [URL]
        do {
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
