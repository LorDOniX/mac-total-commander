import Foundation
import Testing
@testable import CommanderCore

struct FileOperationsTests {
    func sandbox(_ work: (URL) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("commander-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        try work(root)
    }

    @Test(arguments: [
        ("Photo.JPG", false, "Photo", "JPG"), ("a.tar.gz", false, "a.tar", "gz"), ("README", false, "README", ""),
        (".gitignore", false, ".gitignore", ""), ("end.", false, "end.", ""), ("folder.old", true, "folder.old", ""),
    ]) func entryNameSplitsIntoStemAndExtension(name: String, folder: Bool, stem: String, suffix: String) {
        let entry = FileEntry(archiveURL: URL(fileURLWithPath: "/" + name), name: name, directory: folder, size: 0, modified: nil)
        #expect(entry.nameParts.stem == stem && entry.nameParts.suffix == suffix)
    }

    @Test func copyMoveAndCollisionPreserveContents() throws {
        try sandbox { root in
            let source = root.appendingPathComponent("source")
            let destination = root.appendingPathComponent("destination")
            try FileManager.default.createDirectory(at: source, withIntermediateDirectories: false)
            try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: false)
            let file = source.appendingPathComponent("žluťoučký.txt")
            try Data("originál".utf8).write(to: file)
            let copy = FileOperations.transfer([file], to: destination, kind: .copy)
            #expect(copy.completed.count == 1)
            #expect(copy.failures.isEmpty)
            try Data("jiný obsah".utf8).write(to: file)
            let collision = FileOperations.transfer([file], to: destination, kind: .move)
            #expect(collision.completed.isEmpty)
            #expect(collision.failures.count == 1)
            #expect(try String(contentsOf: destination.appendingPathComponent(file.lastPathComponent), encoding: .utf8) == "originál")
            #expect(FileOperations.exists(file))
            let move = FileOperations.transfer([file], to: root, kind: .move)
            #expect(move.completed.count == 1)
            #expect(!FileOperations.exists(file))
            #expect(try String(contentsOf: root.appendingPathComponent(file.lastPathComponent), encoding: .utf8) == "jiný obsah")
        }
    }

    @Test func selfAndDescendantTransfersAreRejected() throws {
        try sandbox { root in
            try FileOperations.createDirectory(named: "folder", in: root)
            let folder = root.appendingPathComponent("folder")
            #expect(FileOperations.transfer([folder], to: root, kind: .copy).failures.count == 1)
            #expect(FileOperations.transfer([folder], to: folder, kind: .move).failures.count == 1)
            let alias = root.appendingPathComponent("alias")
            try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: folder)
            #expect(FileOperations.transfer([folder], to: alias, kind: .copy).failures.count == 1)
        }
    }

    @Test func mixedBatchReportsPartialSuccess() throws {
        try sandbox { root in
            try FileOperations.createDirectory(named: "target", in: root)
            try FileOperations.createFile(named: "one", in: root)
            let missing = root.appendingPathComponent("missing")
            let one = root.appendingPathComponent("one")
            let report = FileOperations.transfer([missing, one], to: root.appendingPathComponent("target"), kind: .copy)
            #expect(report.completed == [one])
            #expect(report.failures.count == 1)
        }
    }

    @Test func namesAndCreationAreValidated() throws {
        for name in ["", ".", "..", "../escape", "a/b", "a:b", "a\0b"] {
            #expect(throws: (any Error).self) { try FileOperations.validateName(name) }
        }
        try sandbox { root in
            try FileOperations.createFile(named: "soubor.txt", in: root)
            #expect(throws: (any Error).self) { try FileOperations.createFile(named: "soubor.txt", in: root) }
            try FileOperations.rename(root.appendingPathComponent("soubor.txt"), to: "nový.txt")
            #expect(FileOperations.exists(root.appendingPathComponent("nový.txt")))
            try FileOperations.createDirectory(named: "složka", in: root)
            #expect(throws: (any Error).self) { try FileOperations.rename(root.appendingPathComponent("nový.txt"), to: "složka") }
        }
    }

    @Test func danglingSymlinkIsNotOverwritten() throws {
        try sandbox { root in
            let link = root.appendingPathComponent("link")
            try FileManager.default.createSymbolicLink(atPath: link.path, withDestinationPath: "missing")
            #expect(FileOperations.exists(link))
            #expect(throws: (any Error).self) { try FileOperations.createFile(named: "link", in: root) }
            let entries = try DirectoryReader.read(root, showHidden: true)
            #expect(entries.count == 1)
            #expect(entries.first?.isSymbolicLink == true)
        }
    }

    @Test func archiveRoundTripAndCollision() throws {
        try sandbox { root in
            try FileOperations.createDirectory(named: "složka s mezerami", in: root)
            let folder = root.appendingPathComponent("složka s mezerami")
            let file = folder.appendingPathComponent("čeština.txt")
            try Data("Ahoj!".utf8).write(to: file)
            let archive = root.appendingPathComponent("balík.zip")
            try FileOperations.zip([folder], to: archive)
            #expect(throws: (any Error).self) { try FileOperations.zip([folder], to: archive) }
            let output = root.appendingPathComponent("rozbaleno")
            try FileOperations.unzip(archive, to: output)
            #expect(try String(contentsOf: output.appendingPathComponent("složka s mezerami/čeština.txt"), encoding: .utf8) == "Ahoj!")
            #expect(throws: (any Error).self) { try FileOperations.unzip(archive, to: output) }
            #expect(throws: (any Error).self) { try FileOperations.zip([folder], to: folder.appendingPathComponent("recursive.zip")) }
        }
    }

    @Test func unsafeArchivesAreRejected() throws {
        for path in ["../escape", "/absolute", "folder/../../escape", "C:/windows", "folder\\..\\escape"] {
            #expect(throws: (any Error).self) { try FileOperations.validateArchivePaths(path) }
        }
        try FileOperations.validateArchivePaths("safe/\nsafe/file.txt\n")
        try sandbox { root in
            let link = root.appendingPathComponent("link")
            try FileManager.default.createSymbolicLink(atPath: link.path, withDestinationPath: "/tmp")
            let archive = root.appendingPathComponent("links.zip")
            try FileOperations.zip([link], to: archive)
            #expect(throws: (any Error).self) { try FileOperations.unzip(archive, to: root.appendingPathComponent("output")) }
            #expect(!FileOperations.exists(root.appendingPathComponent("output")))
        }
    }

    @Test(arguments: ArchiveFormat.writable.filter { $0 != .zip })
    func additionalArchiveFormatsRoundTrip(_ format: ArchiveFormat) throws {
        try sandbox { root in
            let folder = root.appendingPathComponent("-složka")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
            let file = folder.appendingPathComponent("příliš žluťoučký.txt")
            let contents = Data(repeating: 0x45, count: 260_000)
            try contents.write(to: file)
            let archive = root.appendingPathComponent("balík." + format.fileExtension)
            let output = root.appendingPathComponent("rozbaleno")
            try FileOperations.pack([folder], to: archive, format: format)
            try FileOperations.unpack(archive, to: output)
            #expect(try Data(contentsOf: output.appendingPathComponent("-složka/příliš žluťoučký.txt")) == contents)
            #expect(throws: (any Error).self) { try FileOperations.unpack(archive, to: output) }
        }
    }

    @Test func failedTarExtractionDoesNotPublishPartialFiles() throws {
        try sandbox { root in
            let file = root.appendingPathComponent("file")
            let link = root.appendingPathComponent("link")
            let archive = root.appendingPathComponent("links.tar")
            let output = root.appendingPathComponent("unpacked")
            try Data("data".utf8).write(to: file)
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: file)
            try FileOperations.pack([file, link], to: archive, format: .tar)
            #expect(throws: (any Error).self) { try FileOperations.unpack(archive, to: output) }
            #expect(!FileOperations.exists(output))
            #expect(try FileManager.default.contentsOfDirectory(atPath: root.path).sorted() == ["file", "link", "links.tar"])
        }
    }

    @Test func compoundArchiveExtensionsAndAliases() {
        #expect(ArchiveFormat(fileName: "backup.TAR.XZ") == .xzTar)
        #expect(ArchiveFormat(fileName: "backup.tgz") == .gzipTar)
        #expect(ArchiveFormat(fileName: "backup.tbz") == .bzipTar)
        #expect(ArchiveFormat(fileName: "backup.TXZ") == .xzTar)
        #expect(ArchiveFormat(fileName: "backup.RAR") == .rar)
        #expect(ArchiveFormat.baseName(of: "backup.2026.tar.gz") == "backup.2026")
        #expect(ArchiveFormat.baseName(of: "backup.2026.tgz") == "backup.2026")
        #expect(!ArchiveFormat.writable.contains(.rar))
    }

    @Test func treeListsOnlyRealDirectoriesAndRespectsHiddenSetting() throws {
        try sandbox { root in
            for name in ["visible", ".hidden"] { try FileOperations.createDirectory(named: name, in: root) }
            try FileOperations.createFile(named: "file", in: root)
            try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("link"), withDestinationURL: root)
            #expect(try DirectoryReader.readFolders(root, showHidden: false).map(\.lastPathComponent) == ["visible"])
            #expect(try DirectoryReader.readFolders(root, showHidden: true).map(\.lastPathComponent).sorted() == [".hidden", "visible"])
        }
    }

    @Test func foldersFirstCanBeDisabled() throws {
        try sandbox { root in
            try FileOperations.createDirectory(named: "z-folder", in: root)
            try FileOperations.createFile(named: "a-file.txt", in: root)
            let entries = try DirectoryReader.read(root, showHidden: false)
            #expect(DirectoryReader.sorted(entries, by: .name, ascending: true).first?.name == "z-folder")
            #expect(DirectoryReader.sorted(entries, by: .name, ascending: true, foldersFirst: false).first?.name == "a-file.txt")
            #expect(DirectoryReader.sorted(entries, by: .name, ascending: false, foldersFirst: false).first?.name == "z-folder")
        }
    }

    @Test func createsNestedAndMultipleFolders() throws {
        try sandbox { root in
            let created = try FileOperations.createDirectories("a/b/c|d|a", in: root)
            #expect(created.map(\.path) == ["a/b/c", "d", "a"].map { root.appendingPathComponent($0).path })
            #expect(created.allSatisfy(FileOperations.exists))
            for invalid in ["new|", "new|../x", "/new", "new|d"] {
                #expect(throws: (any Error).self) { try FileOperations.createDirectories(invalid, in: root) }
            }
            #expect(!FileOperations.exists(root.appendingPathComponent("new")))
        }
    }

    @Test func leadingFoldersStaySortedByName() throws {
        try sandbox { root in
            for name in ["b", "a"] { try FileOperations.createDirectory(named: name, in: root) }
            try Data(count: 10).write(to: root.appendingPathComponent("big"))
            try Data(count: 1).write(to: root.appendingPathComponent("small"))
            let entries = try DirectoryReader.read(root, showHidden: false)
            #expect(DirectoryReader.sorted(entries, by: .size, ascending: false).map(\.name) == ["a", "b", "big", "small"])
            #expect(DirectoryReader.sorted(entries, by: .name, ascending: false).map(\.name) == ["b", "a", "small", "big"])
        }
    }

    @Test func hiddenFilesNaturalSortingAndSearch() throws {
        try sandbox { root in
            try FileOperations.createDirectory(named: "z-folder", in: root)
            for name in ["file10.txt", "file2.txt", ".secret.txt"] { try FileOperations.createFile(named: name, in: root) }
            try FileOperations.createFile(named: "nested.txt", in: root.appendingPathComponent("z-folder"))
            let entries = try DirectoryReader.read(root, showHidden: false)
            #expect(entries.count == 3)
            #expect(try DirectoryReader.read(root, showHidden: true).count == 4)
            let sorted = DirectoryReader.sorted(entries, by: .name, ascending: true)
            #expect(sorted.map(\.name) == ["z-folder", "file2.txt", "file10.txt"])
            #expect(DirectoryReader.sorted(entries, by: .name, ascending: false).first?.isDirectory == true)
            let search = try SearchService.search(in: root, query: ".txt", showHidden: false)
            #expect(search.matches.count == 3)
            #expect(try SearchService.search(in: root, query: ".txt", showHidden: true).matches.count == 4)
            #expect(try SearchService.search(in: root, query: ".txt", showHidden: true, limit: 1).reachedLimit)
            #expect(try DirectoryReader.directory(at: "z-folder", relativeTo: root) == root.appendingPathComponent("z-folder"))
        }
    }

    @Test func deleteRemovesItemsButNotLinkTargetsAndReportsFailures() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("commander-delete-\(UUID().uuidString)")
        try fm.createDirectory(at: root.appendingPathComponent("folder/sub"), withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        func url(_ name: String) -> URL { root.appendingPathComponent(name) }
        for name in ["folder/sub/a.txt", "target.txt", "locked.txt", "kept.txt"] { try Data("x".utf8).write(to: url(name)) }
        try fm.createSymbolicLink(at: url("link"), withDestinationURL: url("target.txt"))
        try fm.setAttributes([.immutable: true], ofItemAtPath: url("locked.txt").path)
        defer { try? fm.setAttributes([.immutable: false], ofItemAtPath: url("locked.txt").path) }

        let report = FileOperations.delete(["folder", "locked.txt", "link"].map(url))
        #expect(report.completed.map(\.lastPathComponent) == ["folder", "link"])
        #expect(report.failures.count == 1 && report.failures[0].hasPrefix("locked.txt"))
        #expect(try fm.contentsOfDirectory(atPath: root.path).sorted() == ["kept.txt", "locked.txt", "target.txt"])
    }

    @Test func deleteRefusesFoldersWithAMountedDisk() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("commander-mount-\(UUID().uuidString)")
        let disk = root.appendingPathComponent("Volumes/Disk")
        try fm.createDirectory(at: disk, withIntermediateDirectories: true)
        try fm.createDirectory(at: root.appendingPathComponent("Volumes/Disk 2"), withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        try Data("x".utf8).write(to: disk.appendingPathComponent("a.txt"))
        for source in [disk, root.appendingPathComponent("Volumes")] {
            #expect(FileOperations.delete([source], volumes: [URL(fileURLWithPath: "/"), disk]).failures.count == 1)
        }
        #expect(fm.fileExists(atPath: disk.appendingPathComponent("a.txt").path))
        let other = FileOperations.delete([root.appendingPathComponent("Volumes/Disk 2"), disk.appendingPathComponent("a.txt")], volumes: [disk])
        #expect(other.completed.count == 2 && other.failures.isEmpty)
    }
}
