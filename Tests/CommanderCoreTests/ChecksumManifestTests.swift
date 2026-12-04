import Darwin
import Foundation
import Testing
@testable import CommanderCore

struct ChecksumManifestTests {
    private let sha256 = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"

    private func withDirectory(_ work: (URL) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("manifest-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        try work(directory)
    }

    @Test func verifiesRelativeAbsoluteDuplicateAndMissingFiles() throws {
        try withDirectory { directory in
            let source = directory.appendingPathComponent("český soubor.txt")
            try Data("abc".utf8).write(to: source)
            let manifest = directory.appendingPathComponent("checksums")
            let wrong = String(repeating: "0", count: 64)
            let content = "\u{FEFF}# comment\n\n\(sha256.uppercased()) *\(source.lastPathComponent)\n\(wrong)  \(source.path)\n\(sha256)  missing"
            try Data(content.utf8).write(to: manifest)

            let loaded = try ChecksumManifest.load(manifest)
            #expect(loaded.algorithm == .sha256)
            #expect(loaded.entries.map(\.id) == [3, 4, 5])
            let report = loaded.verify()
            #expect(!report.cancelled)
            guard case .match? = report.statuses[3],
                  case .mismatch(let actual)? = report.statuses[4],
                  case .readError? = report.statuses[5] else {
                Issue.record("Expected a match, mismatch, and read error")
                return
            }
            #expect(actual == sha256)
        }
    }

    @Test func exportedSHA512RoundTripsEscapedFilenames() throws {
        try withDirectory { directory in
            let source = directory.appendingPathComponent("střed\\doslova\\n\nskutečný\r")
            try Data("abc".utf8).write(to: source)
            let target = directory.appendingPathComponent("SHA512SUMS")
            try ChecksumService.export(ChecksumService.calculate([source], algorithm: .sha512), to: target)

            let manifest = try ChecksumManifest.load(target)
            #expect(manifest.algorithm == .sha512)
            #expect(manifest.entries.map(\.url.path) == [source.path])
            guard case .match? = manifest.verify().statuses[1] else {
                Issue.record("Exported checksum did not verify")
                return
            }
        }
    }

    @Test func malformedRecordsAndSpecialManifestFilesAreRejected() throws {
        try withDirectory { directory in
            let manifest = directory.appendingPathComponent("manifest")
            for content in [
                "# prázdný\n", "\(sha256)  ", "\(sha256)  file\0name", "\\\(sha256)  bad\\q",
                "\(sha256)  file\nnot a checksum", "\(sha256)  one\n\(String(repeating: "a", count: 128))  two"
            ] {
                try Data(content.utf8).write(to: manifest)
                #expect(throws: (any Error).self) { try ChecksumManifest.load(manifest) }
            }
            try Data(repeating: 32, count: 8 * 1024 * 1024 + 1).write(to: manifest)
            #expect(throws: (any Error).self) { try ChecksumManifest.load(manifest) }
            let fifo = directory.appendingPathComponent("fifo")
            try #require(mkfifo(fifo.path, 0o600) == 0)
            #expect(throws: (any Error).self) { try ChecksumManifest.load(fifo) }
        }
    }

    @Test func stopLeavesUnprocessedRowsUnverified() throws {
        try withDirectory { directory in
            try Data("abc".utf8).write(to: directory.appendingPathComponent("first"))
            try Data(repeating: 0x41, count: 2_000_000).write(to: directory.appendingPathComponent("second"))
            let url = directory.appendingPathComponent("manifest")
            try Data("\(sha256)  first\n\(sha256)  second\n".utf8).write(to: url)
            let manifest = try ChecksumManifest.load(url)
            let stop = ChecksumCancellation()
            let outcome = manifest.verify(cancellation: stop) {
                if $0.processedFiles == 1 && $0.bytesRead > 3 { stop.cancel() }
            }
            #expect(outcome.cancelled)
            guard case .match? = outcome.statuses[1] else {
                Issue.record("Completed row was lost")
                return
            }
            #expect(outcome.statuses[2] == nil)
        }
    }
}
