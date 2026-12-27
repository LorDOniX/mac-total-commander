import CommanderCore
import Foundation
import Testing
@testable import MacCommander

@MainActor struct CommandLineTests {
    private func withFolder(_ body: (URL) async throws -> Void) async throws {
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("command line-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root.appendingPathComponent("my folder"), withIntermediateDirectories: true)
        try Data().write(to: root.appendingPathComponent("a b.txt"))
        try await body(root)
    }

    private func wait(location: SourceLocation = #_sourceLocation, for condition: () -> Bool) async throws {
        // The condition may have side effects, so it is not repeated once it holds.
        for _ in 0..<500 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        Issue.record("The condition was not met in time.", sourceLocation: location)
    }

    @Test func historyReturnsToAnEmptyLine() {
        var history = CommandHistory()
        #expect(history.move(-1) == nil)
        for command in ["ls", "pwd", "ls"] { history.add(command) }
        #expect(history.commands == ["pwd", "ls"])
        #expect(history.move(-1) == "ls" && history.move(-1) == "pwd" && history.move(-1) == "pwd")
        #expect(history.move(1) == "ls" && history.move(1) == "")
    }

    @Test func insertsNamesAndChangesTheFolder() async throws {
        try await withFolder { root in
            let model = CommanderModel()
            model.left = PaneState(paths: [root.path])
            model.activeLeft = true
            let tab = model.tab
            tab.refresh(showHidden: false)
            try await wait { !tab.loading }
            tab.moveCursor(to: try #require(tab.visibleEntries.first { $0.name == "a b.txt" }).url)
            model.commandText = "cat"
            model.insertIntoCommandLine(.name)
            #expect(model.commandText == "cat 'a b.txt' ")
            model.commandText = "cd 'my folder'"
            model.runCommandLine()
            #expect(tab.directory.lastPathComponent == "my folder" && model.commandText.isEmpty && model.terminal == nil)
            model.commandText = "cd .."
            model.runCommandLine()
            #expect(tab.directory.lastPathComponent == root.lastPathComponent)
            model.commandText = "cd missing"
            model.runCommandLine()
            #expect(model.alertMessage != nil && model.commandText == "cd missing")
            model.browseCommandHistory(-1)
            #expect(model.commandText == "cd ..")
            try await wait { !tab.loading }
        }
    }

    @Test func terminalRunsInTheFolderAndRefusesWhileBusy() async throws {
        try await withFolder { root in
            let folder = root.appendingPathComponent("my folder")
            let terminal = CommanderTerminal(directory: root, shell: "/bin/sh")
            // An interactive shell ignores a plain stop and would keep pipes of parallel tests open.
            defer {
                let process = terminal.view.process!
                let running = tcgetpgrp(process.childfd)
                if running > 1 { kill(-running, SIGKILL) }
                if process.shellPid > 1 { kill(process.shellPid, SIGKILL) }
            }
            #expect(throws: (any Error).self) { try terminal.run("echo a\necho b", in: folder) }
            try terminal.run("echo one > out.txt", in: folder)
            let output = folder.appendingPathComponent("out.txt")
            try await wait { (try? String(contentsOf: output, encoding: .utf8)) == "one\n" }
            // The shell takes the terminal back just after the command ends.
            let started = folder.appendingPathComponent("started")
            try await wait { (try? terminal.run("touch started; sleep 30", in: folder)) != nil }
            try await wait { FileManager.default.fileExists(atPath: started.path) }
            try await wait { (try? terminal.run("echo two > out.txt", in: folder)) == nil }
            #expect(try String(contentsOf: output, encoding: .utf8) == "one\n")
        }
    }
}
