import Darwin
import Foundation
import Testing
@testable import CommanderCore

struct ChecksumTests {
    private func sandbox(_ work: (URL) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("commander-checksum-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        try work(root)
    }

    private func shasum(_ arguments: [String]) throws -> (Int32, String) {
        let task = Process()
        let pipe = Pipe()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/shasum")
        task.arguments = arguments
        task.standardOutput = pipe
        task.standardError = pipe
        try task.run()
        let output = pipe.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        return (task.terminationStatus, String(decoding: output, as: UTF8.self))
    }

    @Test func knownVectorsAndRepeatedInputs() throws {
        try sandbox { root in
            let empty = root.appendingPathComponent("empty")
            let abc = root.appendingPathComponent("abc")
            try Data().write(to: empty)
            try Data("abc".utf8).write(to: abc)
            let sha256 = ChecksumService.calculate([empty, abc, abc], algorithm: .sha256)
            #expect(sha256.complete)
            #expect(sha256.results.count == 2)
            #expect(sha256.results[0].digest == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
            #expect(sha256.results[1].digest == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
            let sha512 = ChecksumService.calculate([abc], algorithm: .sha512)
            #expect(sha512.complete)
            #expect(sha512.results[0].digest == "ddaf35a193617abacc417349ae20413112e6fa4e89a97ea20a9eeee64b55d39a2192992a274fc1a836ba3c23a3feebbd454d4423643ce80e2a9ac94fa54ca49f")
        }
    }

    @Test func streamingAndEscapedManifestMatchSystemShasum() throws {
        try sandbox { root in
            let names = ["čeština mezera.bin", "zpět\\název\nřádek.bin", "carriage\rreturn.bin"]
            let sources = names.map { root.appendingPathComponent($0) }
            var payload = Data((0..<256).map(UInt8.init))
            for _ in 0..<13 { payload.append(payload) }
            for url in sources { try payload.write(to: url) }
            for algorithm in ChecksumAlgorithm.allCases {
                let report = ChecksumService.calculate(sources, algorithm: algorithm)
                #expect(report.complete)
                let option = algorithm == .sha256 ? "256" : "512"
                let reference = try shasum(["-a", option, sources[0].path])
                #expect(reference.0 == 0)
                #expect(reference.1.hasPrefix(report.results[0].digest! + "  "))
                let destination = root.appendingPathComponent(algorithm.manifestName)
                try ChecksumService.export(report, to: destination)
                let verified = try shasum(["-a", option, "-c", destination.path])
                #expect(verified.0 == 0, "\(verified.1)")
                #expect(!verified.1.contains("FAILED"))
            }
        }
    }

    @Test func rejectsFoldersLinksFifosMissingAndRemoteWithoutBlockingLaterFiles() throws {
        try sandbox { root in
            let file = root.appendingPathComponent("data")
            try Data("abc".utf8).write(to: file)
            let link = root.appendingPathComponent("link")
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: file)
            let fifo = root.appendingPathComponent("fifo")
            #expect(mkfifo(fifo.path, 0o600) == 0)
            let remote = try #require(URL(string: "file://example.com/tmp/data"))
            let report = ChecksumService.calculate([root, link, fifo, root.appendingPathComponent("missing"), remote, file], algorithm: .sha256)
            #expect(!report.complete)
            #expect(report.results.filter { $0.error != nil }.count == 5)
            #expect(report.results.last?.digest != nil)
            #expect(throws: (any Error).self) { try report.manifest() }
        }
    }

    @Test func cancellationKeepsCompletedHashesAndDoesNotPublishActiveHash() throws {
        try sandbox { root in
            let first = root.appendingPathComponent("first")
            let large = root.appendingPathComponent("large")
            try Data("abc".utf8).write(to: first)
            let original = Data(repeating: 0x4a, count: 3_000_000)
            try original.write(to: large)
            let control = ChecksumCancellation()
            let report = ChecksumService.calculate([first, large], algorithm: .sha256, cancellation: control) { value in
                if value.bytesRead > 3 { control.cancel() }
            }
            #expect(report.cancelled)
            #expect(!report.complete)
            #expect(report.results.count == 1)
            #expect(report.results.first?.url == first)
            #expect(try Data(contentsOf: large) == original)
            #expect(throws: (any Error).self) { try ChecksumService.export(report, to: root.appendingPathComponent("partial")) }
            #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("partial").path))
            let stopped = ChecksumCancellation()
            stopped.cancel()
            #expect(ChecksumService.calculate([first], algorithm: .sha512, cancellation: stopped).results.isEmpty)
        }
    }

    @Test func detectsTruncationGrowthAndReplacementDuringRead() throws {
        try sandbox { root in
            for mode in ["truncate", "grow", "replace"] {
                let file = root.appendingPathComponent(mode)
                try Data(repeating: 1, count: 2_000_000).write(to: file)
                let report = ChecksumService.calculate([file], algorithm: .sha256) { value in
                    guard value.bytesRead == 1_048_576 else { return }
                    if mode == "replace" {
                        try? FileManager.default.moveItem(at: file, to: root.appendingPathComponent("old"))
                        try? Data("new".utf8).write(to: file)
                    } else if let handle = try? FileHandle(forWritingTo: file) {
                        defer { try? handle.close() }
                        if mode == "truncate" { try? handle.truncate(atOffset: 3) }
                        else { _ = try? handle.seekToEnd(); try? handle.write(contentsOf: Data("appended".utf8)) }
                    }
                }
                #expect(!report.complete)
                #expect(report.results.first?.digest == nil)
                #expect(report.results.first?.error?.contains("změnil") == true)
            }
        }
    }

    @Test func exportNeverOverwritesExistingFilesOrDanglingLinksAndCleansStaging() throws {
        try sandbox { root in
            let file = root.appendingPathComponent("source")
            let original = Data("abc".utf8)
            try original.write(to: file)
            let report = ChecksumService.calculate([file], algorithm: .sha256)
            #expect(throws: (any Error).self) { try ChecksumService.export(report, to: file) }
            #expect(try Data(contentsOf: file) == original)
            let link = root.appendingPathComponent("dangling")
            try FileManager.default.createSymbolicLink(atPath: link.path, withDestinationPath: "missing")
            #expect(throws: (any Error).self) { try ChecksumService.export(report, to: link) }
            #expect(try FileManager.default.destinationOfSymbolicLink(atPath: link.path) == "missing")
            #expect(try FileManager.default.contentsOfDirectory(atPath: root.path).sorted() == ["dangling", "source"])
        }
    }

    @Test func expectedHashRequiresExactAsciiHexAndAcceptsOuterWhitespaceAndCase() {
        for algorithm in ChecksumAlgorithm.allCases {
            let hash = String(repeating: "aB09", count: algorithm.hexLength / 4)
            #expect(algorithm.normalizedHash(" \n" + hash + "\t") == hash.lowercased())
            for invalid in ["", hash + "a", String(hash.dropLast()), hash + " filename", "z" + hash.dropFirst(), " " + hash.dropLast(), String(repeating: "０", count: algorithm.hexLength)] {
                #expect(algorithm.normalizedHash(invalid) == nil)
            }
        }
    }
}
