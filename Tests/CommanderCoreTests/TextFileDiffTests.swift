import Foundation
import Testing
@testable import CommanderCore

struct TextFileDiffTests {
    private func withFiles(_ a: Data, _ b: Data, _ body: (URL, URL) throws -> Void) throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("commander-text-diff-\(UUID().uuidString)")
        try fm.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: dir) }
        let left = dir.appendingPathComponent("left")
        let right = dir.appendingPathComponent("right")
        try a.write(to: left)
        try b.write(to: right)
        try body(left, right)
    }

    @Test func changedLinesHaveLeftAndRightCoordinates() throws {
        try withFiles(Data("start\nstarý\nshared\nend\n".utf8), Data("start\nnový\nshared\ninserted\nend\n".utf8)) { left, right in
            let diff = try TextFileDiff.read(left: left, right: right)
            #expect(diff.additions == 2)
            #expect(diff.removals == 1)
            #expect(diff.lines.map(\.text) == ["start", "starý", "nový", "shared", "inserted", "end"])
            #expect(diff.lines.map(\.kind) == [.context, .removed, .added, .context, .added, .context])
            #expect(diff.lines.map(\.leftNumber) == [1, 2, nil, 3, nil, 4])
            #expect(diff.lines.map(\.rightNumber) == [1, nil, 2, 3, 4, 5])
        }
    }

    @Test func preservesLineEndingsBOMAndEmptyLines() throws {
        try withFiles(Data("\u{FEFF}hello\r\n\nend".utf8), Data("hello\n\nend\n".utf8)) { left, right in
            let diff = try TextFileDiff.read(left: left, right: right)
            #expect(diff.additions == 2)
            #expect(diff.removals == 2)
            #expect(diff.lines.map(\.ending) == [.crlf, .lf, .lf, .none, .lf])
            #expect(diff.lines.map(\.hasBOM) == [true, false, false, false, false])
            #expect(diff.lines[2].text.isEmpty)
        }
        try withFiles(Data(), Data("\n".utf8)) { left, right in
            let diff = try TextFileDiff.read(left: left, right: right)
            #expect(diff.lines.map(\.kind) == [.added])
            #expect(diff.lines.first?.text == "")
        }
    }

    @Test func rejectsBinaryOversizedAndSymbolicInputs() throws {
        for data in [Data([0xC0, 0x80]), Data([0, 10]),
                     Data(repeating: 10, count: TextFileDiff.maxLines + 1),
                     Data(repeating: 65, count: TextFileDiff.maxLineBytes + 1),
                     Data(repeating: 65, count: TextFileDiff.maxBytes + 1)] {
            try withFiles(Data(), data) { left, right in
                #expect(throws: (any Error).self) { try TextFileDiff.read(left: left, right: right) }
            }
        }
        try withFiles(Data(), Data()) { left, right in
            let link = right.deletingLastPathComponent().appendingPathComponent("link")
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: right)
            #expect(throws: (any Error).self) { try TextFileDiff.read(left: left, right: link) }
        }
    }
}
