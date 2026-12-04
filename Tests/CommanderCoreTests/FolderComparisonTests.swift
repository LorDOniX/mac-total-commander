import Darwin
import Foundation
import Testing
@testable import CommanderCore

struct FolderComparisonTests {
    @Test func comparesMetadataTypesLinksAndExactNames() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("compare-\(UUID().uuidString)")
        let left = root.appendingPathComponent("left")
        let right = root.appendingPathComponent("right")
        defer { try? fm.removeItem(at: root) }
        for folder in [left, right] {
            try fm.createDirectory(at: folder.appendingPathComponent("subfolder"), withIntermediateDirectories: true)
            let fifo = folder.appendingPathComponent("pipe")
            try #require(mkfifo(fifo.path, 0o600) == 0)
        }

        let epoch = Date(timeIntervalSince1970: 1_700_000_000)
        func write(_ name: String, to folder: URL, text: String = "abc", timeOffset: TimeInterval = 0) throws {
            let url = folder.appendingPathComponent(name)
            try Data(text.utf8).write(to: url)
            try fm.setAttributes([.modificationDate: epoch.addingTimeInterval(timeOffset)], ofItemAtPath: url.path)
        }
        for name in ["metadata", "size", "date", "both"] { try write(name, to: left) }
        try write("metadata", to: right, text: "xyz")
        try write("size", to: right, text: "different")
        try write("date", to: right, timeOffset: 60)
        try write("both", to: right, text: "different", timeOffset: 60)
        try write("Name", to: left)
        try write("name", to: right)
        try write(".hidden", to: left)
        try write("collision", to: left)
        try fm.createDirectory(at: right.appendingPathComponent("collision"), withIntermediateDirectories: false)
        try fm.createSymbolicLink(atPath: left.appendingPathComponent("link").path, withDestinationPath: "missing-a")
        try fm.createSymbolicLink(atPath: right.appendingPathComponent("link").path, withDestinationPath: "missing-b")

        let comparison = try FolderComparison.read(left: left, right: right, showHidden: false)
        let rows = Dictionary(uniqueKeysWithValues: comparison.rows.map { ($0.name, $0.status) })
        #expect(rows == [
            "metadata": .sameMetadata, "size": .differentFile(size: true, date: false),
            "date": .differentFile(size: false, date: true), "both": .differentFile(size: true, date: true),
            "Name": .onlyLeft, "name": .onlyRight, "collision": .differentType, "subfolder": .subfolders,
            "link": .differentLink, "pipe": .unchecked
        ])
        let includingHidden = try FolderComparison.read(left: left, right: right, showHidden: true)
        #expect(includingHidden.rows.first { $0.name == ".hidden" }?.status == .onlyLeft)
        #expect(throws: (any Error).self) {
            try FolderComparison.read(left: left, right: right.appendingPathComponent("missing"), showHidden: true)
        }
        let contents = try FolderComparison.read(left: left, right: right, showHidden: false, mode: .contents)
        let byName = Dictionary(uniqueKeysWithValues: contents.rows.map { ($0.name, $0.status) })
        #expect(byName == [
            "metadata": .differentContent, "size": .differentContent, "date": .sameContent, "both": .differentContent,
            "Name": .onlyLeft, "name": .onlyRight, "collision": .differentType, "subfolder": .subfolders,
            "link": .differentLink, "pipe": .unchecked
        ])
    }

    @Test func comparesBeyondFirstBlockAndDetectsReplacedFiles() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("compare-content-\(UUID().uuidString)")
        let left = root.appendingPathComponent("left")
        let right = root.appendingPathComponent("right")
        defer { try? fm.removeItem(at: root) }
        for folder in [left, right] {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data().write(to: folder.appendingPathComponent("empty"))
        }
        let leftFile = left.appendingPathComponent("large")
        let rightFile = right.appendingPathComponent("large")
        let payload = Data(repeating: 1, count: 2_100_000)
        var different = payload
        different[different.count - 1] = 2
        try payload.write(to: leftFile)
        try different.write(to: rightFile)

        let report = try FolderComparison.read(left: left, right: right, showHidden: true, mode: .contents)
        #expect(report.rows.map(\.status) == [.sameContent, .differentContent])
        try payload.write(to: rightFile)
        let duringChange = try FolderComparison.read(left: left, right: right, showHidden: true, mode: .contents, progress: { value in
            if value.currentName == "large", value.bytesCompared == 1_048_576 {
                try? payload.write(to: rightFile, options: .atomic)
            }
        })
        #expect(duringChange.rows.map(\.status) == [.sameContent, .readError])
        #expect(duringChange.rows.last?.contentError?.contains("změnil") == true)

        let stop = ChecksumCancellation()
        #expect(throws: CancellationError.self) {
            try FolderComparison.read(left: left, right: right, showHidden: true, mode: .contents,
                                      isCancelled: { stop.isCancelled }, progress: { value in
                if value.bytesCompared > 0 { stop.cancel() }
            })
        }
    }
}
