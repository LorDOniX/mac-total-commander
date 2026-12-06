import Foundation
import Testing
@testable import CommanderCore

struct SearchCriteriaTests {
    private func withDirectory(_ body: (URL) throws -> Void) throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("commander-search-\(UUID().uuidString)")
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: root) }
        try body(root)
    }

    @Test func combinesMasksSizeDatesAndHiddenItems() throws {
        try withDirectory { root in
            let fm = FileManager.default
            let nested = root.appendingPathComponent("nested")
            try fm.createDirectory(at: nested, withIntermediateDirectories: false)
            let boundary = Date(timeIntervalSince1970: 1_700_000_000)
            func file(_ folder: URL, _ name: String, _ size: Int, _ offset: TimeInterval) throws {
                let url = folder.appendingPathComponent(name)
                try Data(repeating: 65, count: size).write(to: url)
                try fm.setAttributes([.modificationDate: boundary.addingTimeInterval(offset)], ofItemAtPath: url.path)
            }
            try file(root, "počítač.TXT", 3, 0)
            try file(nested, "nested.md", 5, 59)
            try file(nested, ".hidden.txt", 4, 5)
            try file(root, "wrong.json", 4, 0)
            try file(root, "outside.txt", 4, 60)
            try file(root, "past.md", 4, -1)
            try file(root, "large.txt", 6, 0)
            try file(root, "small.txt", 2, 0)
            try fm.createDirectory(at: root.appendingPathComponent("folder.txt"), withIntermediateDirectories: false)
            try fm.createSymbolicLink(atPath: root.appendingPathComponent("link.txt").path, withDestinationPath: "počítač.TXT")

            var criteria = SearchCriteria()
            criteria.name = "*.txt;*.md"
            criteria.nameMode = .mask
            criteria.minimumBytes = 3
            criteria.maximumBytes = 5
            criteria.modifiedOnOrAfter = boundary
            criteria.modifiedBefore = boundary.addingTimeInterval(60)
            let report = try SearchService.search(in: root, criteria: criteria, showHidden: false)
            #expect(Set(report.matches.map(\.name)) == ["počítač.TXT", "nested.md"])
            let includingHidden = try SearchService.search(in: root, criteria: criteria, showHidden: true)
            #expect(Set(includingHidden.matches.map(\.name)) == ["počítač.TXT", "nested.md", ".hidden.txt"])
        }
    }

    @Test func filtersWithoutNameAndRejectsImpossibleRanges() throws {
        try withDirectory { root in
            let fm = FileManager.default
            let folder = root.appendingPathComponent("folder")
            try fm.createDirectory(at: folder, withIntermediateDirectories: false)
            try Data().write(to: folder.appendingPathComponent("file"))
            try fm.createSymbolicLink(atPath: root.appendingPathComponent("link").path, withDestinationPath: "folder")
            var criteria = SearchCriteria()
            criteria.kind = .directories
            #expect(try SearchService.search(in: root, criteria: criteria, showHidden: false).matches.map(\.name) == ["folder"])
            criteria.kind = .links
            #expect(try SearchService.search(in: root, criteria: criteria, showHidden: false).matches.map(\.name) == ["link"])
            criteria.kind = .any
            criteria.maximumBytes = 0
            #expect(try SearchService.search(in: root, criteria: criteria, showHidden: false).matches.map(\.name) == ["file"])
            criteria.minimumBytes = 1
            #expect(throws: (any Error).self) { try SearchService.search(in: root, criteria: criteria, showHidden: false) }
            criteria = SearchCriteria()
            let date = Date()
            criteria.modifiedOnOrAfter = date
            criteria.modifiedBefore = date
            #expect(throws: (any Error).self) { try SearchService.search(in: root, criteria: criteria, showHidden: false) }
        }
    }

    @Test func searchesLiteralTextAndShowsTheFirstMatchingLine() throws {
        try withDirectory { root in
            let sub = root.appendingPathComponent("nested")
            try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: false)
            let file = root.appendingPathComponent("notes.txt")
            try Data("Úvod\r\n\r\nNejdřív žluť[42].\r\nPozději ŽLUŤ[42].".utf8).write(to: file)
            let nested = sub.appendingPathComponent("large.md")
            try Data((String(repeating: "abc", count: 25_000) + "\nDruhá věta: ŽLUŤ[42].\n").utf8).write(to: nested)
            try Data("ŽLUŤ[42]".utf8).write(to: root.appendingPathComponent("ignored.json"))
            try Data("ŽLUŤ4".utf8).write(to: root.appendingPathComponent("literal.txt"))
            var criteria = SearchCriteria(name: "*.txt;*.md")
            criteria.nameMode = .mask
            criteria.content = "ŽLUŤ[42]"
            let report = try SearchService.search(in: root, criteria: criteria, showHidden: false)
            #expect(Set(report.matches.map(\.name)) == ["notes.txt", "large.md"])
            let matches = Dictionary(uniqueKeysWithValues: report.textMatches.map { ($0.key.lastPathComponent, $0.value) })
            #expect(matches["notes.txt"]?.line == 3)
            #expect(matches["notes.txt"]?.snippet == "Nejdřív žluť[42].")
            #expect(matches["large.md"]?.line == 2)

            criteria.contentCaseSensitive = true
            let exact = try SearchService.search(in: root, criteria: criteria, showHidden: false)
            let exactNotes = exact.textMatches.first { $0.key.lastPathComponent == "notes.txt" }?.value
            #expect(exactNotes?.line == 4)
        }
    }

    @Test func contentSearchSkipsBinaryOversizedFilesAndSymbolicLinks() throws {
        try withDirectory { root in
            let good = root.appendingPathComponent("good.txt")
            try Data("MATCH".utf8).write(to: good)
            try Data([0, 0x4D, 0x41, 0x54, 0x43, 0x48]).write(to: root.appendingPathComponent("binary"))
            try Data([0xFF, 0x4D, 0x41, 0x54, 0x43, 0x48]).write(to: root.appendingPathComponent("not-utf8"))
            let large = root.appendingPathComponent("over-limit")
            try Data("MATCH".utf8).write(to: large)
            let handle = try FileHandle(forWritingTo: large)
            try handle.truncate(atOffset: UInt64(SearchService.maxContentBytes + 1))
            try handle.close()
            try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("link.txt"), withDestinationURL: good)
            var criteria = SearchCriteria()
            criteria.content = "MATCH"
            let report = try SearchService.search(in: root, criteria: criteria, showHidden: false)
            #expect(report.matches.map(\.name) == ["good.txt"])
            #expect(report.textMatches.values.first?.line == 1)
            #expect(report.skippedContents == 3)
            #expect(report.skippedDirectories == 0)
            criteria.kind = .directories
            #expect(throws: (any Error).self) { try SearchService.search(in: root, criteria: criteria, showHidden: false) }
        }
    }
}
