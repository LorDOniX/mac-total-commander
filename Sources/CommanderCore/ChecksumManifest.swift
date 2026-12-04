import Foundation

public struct ChecksumManifest: Sendable {
    public struct Entry: Identifiable, Sendable {
        public let id: Int
        public let url: URL
        public let expected: String
    }

    public let url: URL
    public let algorithm: ChecksumAlgorithm
    public let entries: [Entry]

    public static func load(_ url: URL, cancellation: ChecksumCancellation = ChecksumCancellation()) throws -> Self {
        let (file, info) = try RegularFile.open(url)
        defer { try? file.close() }
        let limit = 8 * 1024 * 1024
        let sizeError = CommanderError.message("Manifest může mít nejvýše 8 MiB.")
        guard info.st_size <= limit else { throw sizeError }
        var bytes = Data()
        while bytes.count <= limit {
            if cancellation.isCancelled { throw CancellationError() }
            guard let block = try file.read(upToCount: min(65_536, limit + 1 - bytes.count)), !block.isEmpty else { break }
            bytes.append(block)
        }
        guard bytes.count <= limit else { throw sizeError }
        try RegularFile.checkUnchanged(url, descriptor: file.fileDescriptor, initial: info)
        let content = bytes.starts(with: [0xEF, 0xBB, 0xBF]) ? bytes.dropFirst(3) : bytes[...]
        var algorithm: ChecksumAlgorithm?
        var entries: [Entry] = []
        let directory = url.deletingLastPathComponent().path
        var remainder = content
        var lineNumber = 0
        while !remainder.isEmpty {
            if cancellation.isCancelled { throw CancellationError() }
            lineNumber += 1
            let end = remainder.firstIndex(of: 10) ?? remainder.endIndex
            let line = remainder[..<end]
            remainder = remainder[end...].dropFirst()
            if line.allSatisfy({ $0 == 32 || $0 == 9 }) || line.first == 35 { continue }
            let malformed = CommanderError.message("Řádek \(lineNumber): očekávám součet SHA-256 nebo SHA-512 a název souboru ve formátu shasum.")
            let escaped = line.first == 92
            let body = escaped ? line.dropFirst() : line[...]
            guard let separator = body.firstIndex(of: 32) else { throw malformed }
            let hashBytes = body[..<separator]
            let tail = body[body.index(after: separator)...]
            guard tail.count >= 2, tail.first == 32 || tail.first == 42,
                  let lineAlgorithm = ChecksumAlgorithm.allCases.first(where: { $0.hexLength == hashBytes.count }),
                  let hash = lineAlgorithm.normalizedHash(String(decoding: hashBytes, as: UTF8.self)),
                  let name = decodeName(tail.dropFirst(), escaped: escaped) else { throw malformed }
            if let algorithm, algorithm != lineAlgorithm {
                throw CommanderError.message("Řádek \(lineNumber): použijte jeden algoritmus pro celý manifest.")
            }
            algorithm = lineAlgorithm
            let path = name.hasPrefix("/") ? name : directory + "/" + name
            let target = URL(fileURLWithPath: path, isDirectory: false)
            entries.append(Entry(id: lineNumber, url: target, expected: hash))
            if entries.count > 25_000 { throw CommanderError.message("Manifest může obsahovat nejvýše 25 000 položek.") }
        }
        guard let algorithm else { throw CommanderError.message("Manifest neobsahuje žádné kontrolní součty.") }
        return Self(url: url, algorithm: algorithm, entries: entries)
    }

    private static func decodeName(_ bytes: Data.SubSequence, escaped: Bool) -> String? {
        guard !bytes.contains(0) else { return nil }
        if !escaped { return String(bytes: bytes, encoding: .utf8) }
        var result: [UInt8] = []
        var iterator = bytes.makeIterator()
        while let byte = iterator.next() {
            if byte == 92 {
                switch iterator.next() {
                case 92: result.append(92)
                case 110: result.append(10)
                default: return nil
                }
            } else {
                result.append(byte)
            }
        }
        return String(bytes: result, encoding: .utf8)
    }

    public struct Verification: Sendable {
        public enum Status: Sendable {
            case match
            case mismatch(actual: String)
            case readError(String)
            case unchecked
        }
        public let statuses: [Int: Status]
        public let cancelled: Bool
    }

    public func verify(cancellation: ChecksumCancellation = ChecksumCancellation(),
                       progress: @Sendable (ChecksumProgress) -> Void = { _ in }) -> Verification {
        let report = ChecksumService.calculate(entries.map(\.url), algorithm: algorithm, cancellation: cancellation, progress: progress)
        let results = Dictionary(uniqueKeysWithValues: report.results.map { (Data($0.url.path.utf8), $0) })
        let statuses = entries.compactMap { entry -> (Int, Verification.Status)? in
            guard let result = results[Data(entry.url.path.utf8)] else { return nil }
            if let digest = result.digest {
                return (entry.id, digest == entry.expected ? .match : .mismatch(actual: digest))
            }
            return (entry.id, .readError(result.error ?? "Soubor se nepodařilo přečíst."))
        }
        return Verification(statuses: Dictionary(uniqueKeysWithValues: statuses), cancelled: report.cancelled)
    }
}
