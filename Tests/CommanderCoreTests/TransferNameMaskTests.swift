import Foundation
import Testing
@testable import CommanderCore

struct TransferNameMaskTests {
    @Test(arguments: [
        ("test1.txt", "*.*", "test1.txt"), ("test1.txt", "a*.*", "aest1.txt"), ("test1.txt", "*_old.*", "test1_old.txt"),
        ("test1.txt", "??x*.bak", "text1.bak"), ("README", "*.*", "README"), ("README", "*.md", "README.md"),
        ("a.tar.gz", "*.zip", "a.tar.zip"), (".gitignore", "*.bak", ".gitignore.bak"), ("a.txt", "*.", "a"),
        ("end.", "*.*", "end."), ("žluťoučký.txt", "?u*.*", "žuuťoučký.txt"), ("a.txt", "new name", "new name"),
    ]) func masksNameAndExtension(name: String, mask: String, expected: String) {
        #expect(TransferNameMask.rename(name, mask: mask) == expected)
    }

    @Test func rejectsSharedAndInvalidNames() throws {
        #expect(try TransferNameMask.names(for: ["a.txt", "b.txt"], mask: "*.bak") == ["a.bak", "b.bak"])
        #expect(throws: (any Error).self) { try TransferNameMask.names(for: ["a.txt", "A.md"], mask: "*.bak") }
        #expect(throws: (any Error).self) { try TransferNameMask.names(for: ["a"], mask: "..") }
    }

    @Test func typedTextIsAFolderANameOrAMask() throws {
        try FileOperationsTests().sandbox { root in
            let folder = root.appendingPathComponent("folder")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
            func parse(_ text: String, _ names: [String] = ["a.txt"]) throws -> (folder: URL, mask: String?) {
                try TransferNameMask.destination(text, relativeTo: root, names: names)
            }
            #expect(try parse(folder.path).folder.path == folder.path && parse(folder.path).mask == nil)
            #expect(try parse(folder.path + "/new.txt").folder.path == folder.path && parse(folder.path + "/new.txt").mask == "new.txt")
            #expect(try parse("*.bak", ["a.txt", "b.txt"]).folder.path == root.path && parse("*.bak", ["a.txt", "b.txt"]).mask == "*.bak")
            #expect(throws: (any Error).self) { try parse("new.txt", ["a.txt", "b.txt"]) }
            #expect(throws: (any Error).self) { try parse("missing/") }
            #expect(throws: (any Error).self) { try parse("missing/new.txt") }
        }
    }

    @Test(arguments: [TransferKind.copy, .move]) func transferPublishesMaskedNames(kind: TransferKind) throws {
        try FileOperationsTests().sandbox { root in
            let files = ["a.txt", "b.txt"].map { root.appendingPathComponent($0) }
            for file in files { try Data(file.lastPathComponent.utf8).write(to: file) }
            try Data("mine".utf8).write(to: root.appendingPathComponent("a.bak"))
            func run(_ mask: String) -> OperationReport {
                FileOperations.transfer(files, to: root, kind: kind, collision: .skip, nameMask: mask, beforeItem: { _, _ in })
            }
            let rejected = run("same.txt")
            #expect(rejected.completed.isEmpty && rejected.failures.count == 1 && files.allSatisfy(FileOperations.exists))
            let report = run("*.bak")
            #expect(report.completed == [files[1]] && report.skipped == [files[0]] && report.failures.isEmpty)
            #expect(try String(contentsOf: root.appendingPathComponent("a.bak"), encoding: .utf8) == "mine")
            #expect(try String(contentsOf: root.appendingPathComponent("b.bak"), encoding: .utf8) == "b.txt")
            #expect(FileOperations.exists(files[0]) && FileOperations.exists(files[1]) == (kind == .copy))
        }
    }
}
