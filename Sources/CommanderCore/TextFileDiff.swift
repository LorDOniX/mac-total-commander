import Foundation

public struct TextFileDiff: Sendable {
    public struct Line: Identifiable, Sendable {
        public enum Kind: Sendable { case context, removed, added }
        public enum Ending: Sendable { case lf, crlf, none }

        public let id: Int
        public let leftNumber: Int?
        public let rightNumber: Int?
        public let kind: Kind
        public let text: String
        public let ending: Ending
        public let hasBOM: Bool
    }

    public let lines: [Line]
    public let additions: Int
    public let removals: Int
    public static let maxBytes = 512 * 1024
    public static let maxLines = 2_000
    public static let maxLineBytes = 8 * 1024

    public static func read(left: URL, right: URL) throws -> Self {
        try Task.checkCancellation()
        let (leftHandle, leftInfo) = try RegularFile.open(left)
        defer { try? leftHandle.close() }
        let (rightHandle, rightInfo) = try RegularFile.open(right)
        defer { try? rightHandle.close() }
        guard leftInfo.st_size <= maxBytes, rightInfo.st_size <= maxBytes else { throw fileSizeError }
        guard let leftData = try RegularFile.readToLimit(leftHandle, limit: maxBytes),
              let rightData = try RegularFile.readToLimit(rightHandle, limit: maxBytes) else { throw fileSizeError }
        try RegularFile.checkUnchanged(left, descriptor: leftHandle.fileDescriptor, initial: leftInfo)
        try RegularFile.checkUnchanged(right, descriptor: rightHandle.fileDescriptor, initial: rightInfo)
        let a = try splitLines(leftData)
        let b = try splitLines(rightData)
        try Task.checkCancellation()

        let difference = b.difference(from: a)
        var removed: Set<Int> = []
        var added: Set<Int> = []
        for change in difference {
            switch change {
            case .remove(let offset, _, _): removed.insert(offset)
            case .insert(let offset, _, _): added.insert(offset)
            }
        }

        var lines: [Line] = []
        var i = 0
        var j = 0
        while i < a.count || j < b.count {
            try Task.checkCancellation()
            if removed.contains(i) {
                lines.append(a[i].display(id: lines.count, left: i + 1, right: nil, kind: .removed))
                i += 1
            } else if added.contains(j) {
                lines.append(b[j].display(id: lines.count, left: nil, right: j + 1, kind: .added))
                j += 1
            } else {
                lines.append(a[i].display(id: lines.count, left: i + 1, right: j + 1, kind: .context))
                i += 1
                j += 1
            }
        }
        return Self(lines: lines, additions: added.count, removals: removed.count)
    }

    private struct InputLine: Equatable {
        let bytes: Data
        let ending: Line.Ending
        let hasBOM: Bool

        func display(id: Int, left: Int?, right: Int?, kind: Line.Kind) -> Line {
            Line(id: id, leftNumber: left, rightNumber: right, kind: kind,
                 text: String(decoding: bytes, as: UTF8.self), ending: ending, hasBOM: hasBOM)
        }
    }

    private static let fileSizeError = CommanderError.message("Náhled podporuje nejvýše 512 KiB na soubor.")

    private static func splitLines(_ data: Data) throws -> [InputLine] {
        let invalidText = CommanderError.message("Náhled vyžaduje text v UTF-8 s konci řádků LF nebo CRLF.")
        guard String(data: data, encoding: .utf8) != nil else { throw invalidText }
        var lines: [InputLine] = []
        var remaining = data[...]
        while !remaining.isEmpty {
            try Task.checkCancellation()
            guard lines.count < maxLines else { throw CommanderError.message("Náhled podporuje nejvýše 2 000 řádků na soubor.") }
            let end = remaining.firstIndex(of: 10) ?? remaining.endIndex
            let terminated = end != remaining.endIndex
            var bytes = remaining[..<end]
            remaining = remaining[end...].dropFirst()
            let crlf = terminated && bytes.last == 13
            if crlf { bytes = bytes.dropLast() }
            let bom = lines.isEmpty && bytes.starts(with: [0xEF, 0xBB, 0xBF])
            if bom { bytes = bytes.dropFirst(3) }
            guard bytes.count <= maxLineBytes else { throw CommanderError.message("Náhled podporuje nejvýše 8 KiB na řádek.") }
            guard bytes.allSatisfy({ $0 == 9 || ($0 >= 32 && $0 != 127) }) else { throw invalidText }
            lines.append(InputLine(bytes: bytes, ending: crlf ? .crlf : (terminated ? .lf : .none), hasBOM: bom))
        }
        return lines
    }
}
