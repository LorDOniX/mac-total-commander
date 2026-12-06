import Darwin
import Foundation
import Testing
@testable import CommanderCore

struct BatchRenameTests {
    private func fixture(_ body: (URL) throws -> Void) throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("commander-rename-test-\(UUID().uuidString)")
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: root) }
        try body(root)
        #expect(try fm.contentsOfDirectory(atPath: root.path).allSatisfy { !$0.hasPrefix(".commander-rename-") })
    }

    private func makeFile(_ root: URL, _ name: String, _ contents: String = "") throws -> FileEntry {
        let url = root.appendingPathComponent(name)
        try Data(contents.utf8).write(to: url)
        return try FileEntry(url: url)
    }

    @Test func masksCounterAndCaseRespectOriginalExtensionAndUnicode() throws {
        try fixture { root in
            let first = try makeFile(root, "Žába.JPG")
            let second = try makeFile(root, "Kůň.PNG")
            let dotfile = try makeFile(root, ".profile")
            var options = BatchRenameOptions()
            options.nameMask = "[N1-2]_[C]"
            options.counterStart = 5
            options.counterStep = 3
            options.counterDigits = 3
            options.letterCase = .lower
            let preview = try BatchRename.preview([first, second, dotfile], options: options)
            #expect(preview.rows.map(\.proposedName) == ["žá_005.jpg", "ků_008.png", ".p_011"])
            #expect(preview.canApply)
            #expect(FileOperations.exists(first.url))
            #expect(!FileOperations.exists(preview.rows[0].target))
        }
    }

    @Test func regexCaptureGroupsAllowSwappingExistingNames() throws {
        try fixture { root in
            let first = try makeFile(root, "ab.txt", "first")
            let second = try makeFile(root, "ba.txt", "second")
            var options = BatchRenameOptions()
            options.find = "^(.)(.)\\.txt$"
            options.replacement = "$2$1.txt"
            options.regularExpression = true
            let plan = try BatchRename.preview([first, second], options: options)
            #expect(plan.canApply)
            let result = try BatchRename.apply(plan)
            #expect(result.failures.isEmpty)
            #expect(result.completed.count == 2)
            #expect(try String(contentsOf: first.url, encoding: .utf8) == "second")
            #expect(try String(contentsOf: second.url, encoding: .utf8) == "first")
        }
    }

    @Test func sameTargetInDifferentFoldersIsAllowedAndLiteralTextStaysLiteral() throws {
        try fixture { root in
            let sibling = root.appendingPathComponent("nested")
            try FileManager.default.createDirectory(at: sibling, withIntermediateDirectories: false)
            let first = try makeFile(root, "PRE.name.txt")
            let second = try makeFile(sibling, "pre.name.txt")
            var options = BatchRenameOptions()
            options.find = "pre.name"
            options.replacement = "new$1"
            let plan = try BatchRename.preview([first, second], options: options)
            #expect(plan.rows.map(\.proposedName) == ["new$1.txt", "new$1.txt"])
            #expect(plan.canApply)
            #expect(try BatchRename.apply(plan).completed.count == 2)
            #expect(FileOperations.exists(root.appendingPathComponent("new$1.txt")))
            #expect(FileOperations.exists(sibling.appendingPathComponent("new$1.txt")))
        }
    }

    @Test func rejectsDuplicateInvalidAndNewlyOccupiedTargets() throws {
        try fixture { root in
            let first = try makeFile(root, "first.txt", "input")
            let second = try makeFile(root, "second.txt")
            var options = BatchRenameOptions()
            options.nameMask = "same"
            #expect(try BatchRename.preview([first, second], options: options).rows.allSatisfy { $0.issue != nil })
            options.nameMask = "bad/path"
            #expect(try !BatchRename.preview([first], options: options).canApply)
            options.nameMask = "[N3-2]"
            #expect(throws: CommanderError.self) { try BatchRename.preview([first], options: options) }
            options.nameMask = "[N]"
            options.find = "["
            options.regularExpression = true
            #expect(throws: CommanderError.self) { try BatchRename.preview([first], options: options) }
            options = BatchRenameOptions()
            options.nameMask = "new_[N]"
            let stale = try BatchRename.preview([first, second], options: options)
            _ = try makeFile(root, "new_second.txt", "other")
            #expect(throws: CommanderError.self) { try BatchRename.apply(stale) }
            #expect(try String(contentsOf: first.url, encoding: .utf8) == "input")
            #expect(!FileOperations.exists(root.appendingPathComponent("new_first.txt")))
            #expect(try String(contentsOf: root.appendingPathComponent("new_second.txt"), encoding: .utf8) == "other")
        }
    }

    @Test func rollsBackEarlierStagingIfLaterSourceCannotBeMoved() throws {
        try fixture { root in
            let first = try makeFile(root, "first.txt", "original")
            let second = try makeFile(root, "locked.txt")
            var options = BatchRenameOptions()
            options.nameMask = "new_[N]"
            let plan = try BatchRename.preview([first, second], options: options)
            try #require(chflags(second.url.path, UInt32(UF_IMMUTABLE)) == 0)
            defer { _ = chflags(second.url.path, 0) }
            let result = try BatchRename.apply(plan)
            #expect(result.completed.isEmpty)
            #expect(result.failures.count == 1)
            #expect(try String(contentsOf: first.url, encoding: .utf8) == "original")
            #expect(FileOperations.exists(second.url))
            #expect(!FileOperations.exists(plan.rows[0].target))
        }
    }

    @Test func allowsCaseOnlyChangesAndRejectsRenamingAnAncestorInTheSameBatch() throws {
        try fixture { root in
            let folder = root.appendingPathComponent("folder", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
            let file = try makeFile(folder, "case.txt", "same")
            var options = BatchRenameOptions()
            options.letterCase = .upper
            let overlapping = try BatchRename.preview([FileEntry(url: folder), file], options: options)
            #expect(!overlapping.canApply)
            let plan = try BatchRename.preview([file], options: options)
            #expect(plan.canApply)
            #expect(try BatchRename.apply(plan).failures.isEmpty)
            #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["CASE.TXT"])
        }
    }
}
