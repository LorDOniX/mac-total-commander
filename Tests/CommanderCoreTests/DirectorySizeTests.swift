import Darwin
import Foundation
import Testing
@testable import CommanderCore

struct DirectorySizeTests {
    private let fm = FileManager.default
    private func sandbox(_ work: (URL) throws -> Void) throws {
        let root = fm.temporaryDirectory.appendingPathComponent("commander-size-\(UUID().uuidString)")
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: root) }
        try work(root)
    }

    @Test func includesHiddenPackagesAndHardLinksWithoutFollowingSymbolicLinks() throws {
        try sandbox { root in
            let folder = root.appendingPathComponent("source")
            try fm.createDirectory(at: folder.appendingPathComponent("sub"), withIntermediateDirectories: true)
            try fm.createDirectory(at: folder.appendingPathComponent("Demo.app/Contents"), withIntermediateDirectories: true)
            try Data(repeating: 1, count: 3).write(to: folder.appendingPathComponent("file"))
            try Data(repeating: 2, count: 4).write(to: folder.appendingPathComponent(".hidden"))
            try Data(repeating: 3, count: 6).write(to: folder.appendingPathComponent("Demo.app/Contents/data"))
            let file = folder.appendingPathComponent("sub/čeština.bin")
            try Data(repeating: 4, count: 10).write(to: file)
            try fm.linkItem(at: file, to: folder.appendingPathComponent("hardlink"))
            try Data(repeating: 5, count: 100).write(to: root.appendingPathComponent("outside"))
            try fm.createSymbolicLink(atPath: folder.appendingPathComponent("external-link").path, withDestinationPath: "../outside")
            try fm.createSymbolicLink(atPath: folder.appendingPathComponent("broken-link").path, withDestinationPath: "missing")
            try fm.createSymbolicLink(atPath: folder.appendingPathComponent("cycle").path, withDestinationPath: ".")
            let report = DirectorySizeService.measure([folder])
            #expect(report.logicalBytes == 33)
            #expect(report.files == 5)
            #expect(report.directories == 4)
            #expect(report.symbolicLinks == 3)
            #expect(!report.incomplete)
            #expect(report.errors.isEmpty)
            #expect(try fm.destinationOfSymbolicLink(atPath: folder.appendingPathComponent("cycle").path) == ".")
        }
    }

    @Test func overlappingAndRepeatedRootsAreCountedOnce() throws {
        try sandbox { root in
            let folder = root.appendingPathComponent("sub")
            try fm.createDirectory(at: folder, withIntermediateDirectories: false)
            let file = folder.appendingPathComponent("file")
            try Data(repeating: 0, count: 11).write(to: file)
            let report = DirectorySizeService.measure([file, folder, root, root, file])
            #expect(report.logicalBytes == 11)
            #expect(report.files == 1)
            #expect(report.directories == 2)
            #expect(!report.incomplete)
        }
    }

    @Test func cancellationReturnsExplicitlyIncompleteSubtotalAndPreservesSource() throws {
        try sandbox { root in
            for index in 0..<20 { try Data(repeating: 0x41, count: 7).write(to: root.appendingPathComponent("\(index).txt")) }
            let control = DirectorySizeCancellation()
            let report = DirectorySizeService.measure([root], cancellation: control) { value in
                if value.files == 2 { control.cancel() }
            }
            #expect(report.cancelled)
            #expect(report.incomplete)
            #expect(report.files == 2)
            #expect(report.logicalBytes == 14)
            #expect(report.unreadableItems == 0)
            #expect(try fm.contentsOfDirectory(atPath: root.path).count == 20)
            let stopped = DirectorySizeCancellation()
            stopped.cancel()
            let beforeStart = DirectorySizeService.measure([root], cancellation: stopped)
            #expect(beforeStart.cancelled)
            #expect(beforeStart.logicalBytes == 0)
            #expect(beforeStart.directories == 0)
        }
    }

    @Test func errorsAreBoundedWhileReadableRootsStillContribute() throws {
        try sandbox { root in
            let file = root.appendingPathComponent("readable")
            try Data(repeating: 1, count: 12).write(to: file)
            let missing = (0..<25).map { root.appendingPathComponent("missing-\($0)") }
            let report = DirectorySizeService.measure(missing + [file])
            #expect(report.logicalBytes == 12)
            #expect(report.files == 1)
            #expect(report.unreadableItems == 25)
            #expect(report.errors.count == 20)
            #expect(report.incomplete)
            #expect(!report.cancelled)
        }
    }

    @Test(.enabled(if: geteuid() != 0)) func unreadableFolderIsReportedWithoutLosingReadableContents() throws {
        try sandbox { root in
            let blocked = root.appendingPathComponent("blocked")
            try fm.createDirectory(at: blocked, withIntermediateDirectories: false)
            try Data(repeating: 1, count: 100).write(to: blocked.appendingPathComponent("secret"))
            try Data(repeating: 2, count: 5).write(to: root.appendingPathComponent("readable"))
            try fm.setAttributes([.posixPermissions: 0o000], ofItemAtPath: blocked.path)
            defer { try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: blocked.path) }
            let report = DirectorySizeService.measure([root])
            #expect(report.logicalBytes == 5)
            #expect(report.files == 1)
            #expect(report.unreadableItems == 1)
            #expect(report.incomplete)
            #expect(report.errors.first?.contains("blocked") == true)
            #expect((try fm.attributesOfItem(atPath: blocked.path)[.posixPermissions] as? NSNumber)?.intValue == 0)
        }
    }

    @Test func emptyFoldersRootLinksAndSpecialFilesAreHandledWithoutBlocking() throws {
        try sandbox { root in
            let empty = DirectorySizeService.measure([root])
            #expect(empty.directories == 1)
            #expect(empty.logicalBytes == 0)
            #expect(!empty.incomplete)
            let link = root.appendingPathComponent("link")
            try fm.createSymbolicLink(atPath: link.path, withDestinationPath: ".")
            let linkOnly = DirectorySizeService.measure([link])
            #expect(linkOnly.symbolicLinks == 1)
            #expect(linkOnly.directories == 0)
            #expect(linkOnly.files == 0)
            #expect(linkOnly.logicalBytes == 0)
            let pipe = root.appendingPathComponent("pipe")
            #expect(mkfifo(pipe.path, 0o600) == 0)
            let special = DirectorySizeService.measure([root])
            #expect(special.otherItems == 1)
            #expect(special.incomplete)
            #expect(!special.cancelled)
        }
    }
}
