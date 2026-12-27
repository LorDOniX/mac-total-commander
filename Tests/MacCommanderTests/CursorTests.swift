import AppKit
import CommanderCore
import Testing
@testable import MacCommander

@MainActor struct CursorTests {
    private func withFolder(_ body: (URL) async throws -> Void) async throws {
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("cursor-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root.appendingPathComponent("folder"), withIntermediateDirectories: true)
        for name in ["a.txt", "b.txt", "c.txt"] { try Data().write(to: root.appendingPathComponent(name)) }
        try await body(root)
    }

    private func loaded(_ tab: FolderTab) async throws {
        for _ in 0..<500 where tab.loading { try await Task.sleep(for: .milliseconds(10)) }
        #expect(!tab.loading && tab.error == nil)
    }

    private func url(_ name: String, in tab: FolderTab) throws -> URL {
        try #require(tab.visibleEntries.first { $0.name == name }).url
    }

    @Test func goingUpReturnsToTheFolderJustLeft() async throws {
        try await withFolder { root in
            let tab = FolderTab(directory: root.appendingPathComponent("folder"))
            tab.navigate(tab.parentDirectory, showHidden: false)
            try await loaded(tab)
            #expect(tab.cursorEntry?.name == "folder" && !tab.parentSelected && tab.selection.isEmpty)
            tab.navigate(root, showHidden: false, cursor: root.appendingPathComponent("b.txt"))
            try await loaded(tab)
            #expect(tab.cursorEntry?.name == "b.txt")
        }
    }

    @Test func commandsUseMarksOrTheCursor() async throws {
        try await withFolder { root in
            let model = CommanderModel()
            model.left = PaneState(paths: [root.path])
            model.activeLeft = true
            let tab = model.tab
            tab.refresh(showHidden: false)
            try await loaded(tab)
            #expect(tab.parentSelected && model.selected.isEmpty)
            tab.moveCursor(to: try url("a.txt", in: tab))
            #expect(model.selected.map(\.name) == ["a.txt"] && tab.selection.isEmpty)
            model.toggleMark()
            tab.markAndAdvance()
            #expect(tab.selection.isEmpty && model.cursorEntry?.name == "b.txt")
            tab.markAndAdvance()
            #expect(model.selected.map(\.name) == ["b.txt"] && model.cursorEntry?.name == "c.txt")
            tab.moveCursor(to: nil)
            #expect(tab.parentSelected && model.selected.map(\.name) == ["b.txt"])
        }
    }

    @Test func otherPanelShowsTheFolderUnderTheCursorOrTheCurrentOne() async throws {
        try await withFolder { root in
            let model = CommanderModel()
            model.left = PaneState(paths: [root.path])
            model.right = PaneState(paths: [NSTemporaryDirectory()])
            model.activeLeft = true
            let tab = model.tab
            let target = model.other.current
            tab.refresh(showHidden: false)
            try await loaded(tab)
            tab.moveCursor(to: try url("folder", in: tab))
            model.openCursorInOtherPanel()
            #expect(target.directory.lastPathComponent == "folder")
            try await loaded(target)
            tab.moveCursor(to: try url("b.txt", in: tab))
            model.openCursorInOtherPanel()
            try await loaded(target)
            #expect(target.directory.lastPathComponent == root.lastPathComponent && target.cursorEntry?.name == "b.txt")
        }
    }

    @Test func quickViewFollowsTheCursorAndClosesWithThePanelSwitch() async throws {
        try await withFolder { root in
            let model = CommanderModel()
            model.left = PaneState(paths: [root.path])
            model.activeLeft = true
            let tab = model.tab
            tab.refresh(showHidden: false)
            try await loaded(tab)
            model.toggleQuickView()
            tab.moveCursor(to: nil)
            #expect(model.quickView && model.quickViewContent == .empty)
            let file = try url("a.txt", in: tab)
            tab.moveCursor(to: file)
            #expect(model.quickViewContent == .file(file))
            let folder = try url("folder", in: tab)
            tab.moveCursor(to: folder)
            #expect(model.quickViewContent == .folder(folder))
            model.switchPanel()
            #expect(!model.quickView && !model.activeLeft)
        }
    }

    @Test func spaceMeasuresAFolderAndItsSizeCounts() async throws {
        try await withFolder { root in
            try Data(count: 1000).write(to: root.appendingPathComponent("folder/inner"))
            try Data(count: 24).write(to: root.appendingPathComponent("a.txt"))
            let model = CommanderModel()
            model.left = PaneState(paths: [root.path])
            model.activeLeft = true
            let tab = model.tab
            tab.refresh(showHidden: false)
            try await loaded(tab)
            let folder = try url("folder", in: tab)
            tab.moveCursor(to: folder)
            model.toggleMark()
            #expect(tab.measuredFolders == [folder])
            for _ in 0..<500 where !tab.measuredFolders.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
            #expect(tab.totals.marked.bytes == 1000 && tab.totals.marked.folders == 1)
            #expect(tab.totals.all.bytes == 1024 && tab.totals.all.files == 3 && tab.totals.all.folders == 1)
            tab.navigate(folder, showHidden: false)
            #expect(tab.folderSizes.isEmpty)
            try await loaded(tab)
        }
    }

    @Test func processedFilesLoseMarksThatCanBeRestored() async throws {
        try await withFolder { root in
            let model = CommanderModel()
            model.left = PaneState(paths: [root.path])
            model.right = PaneState(paths: [root.appendingPathComponent("folder").path])
            model.activeLeft = true
            let tab = model.tab
            tab.refresh(showHidden: false)
            try await loaded(tab)
            try Data("mine".utf8).write(to: root.appendingPathComponent("folder/b.txt"))
            let marks = Set([try url("a.txt", in: tab), try url("b.txt", in: tab)])
            tab.selection = marks
            tab.saveSelection()
            model.startTransfer(model.selected.map(\.url), to: model.other.current.directory, kind: .copy, collision: .skip)
            for _ in 0..<500 where model.busy { try await Task.sleep(for: .milliseconds(10)) }
            try await loaded(tab)
            #expect(model.selected.map(\.name) == ["b.txt"])
            tab.restoreSelection()
            #expect(tab.selection == marks)
        }
    }

    @Test func cursorMovesToANeighbourAfterRemoval() async throws {
        try await withFolder { root in
            let tab = FolderTab(directory: root)
            tab.refresh(showHidden: false)
            try await loaded(tab)
            tab.selection = [try url("a.txt", in: tab)]
            tab.moveCursor(to: try url("b.txt", in: tab))
            try FileManager.default.removeItem(at: root.appendingPathComponent("b.txt"))
            tab.refresh(showHidden: false)
            try await loaded(tab)
            #expect(tab.cursorEntry?.name == "c.txt" && tab.selection.count == 1)
        }
    }

    @Test func hiddenParentRowLeavesTheCursorOnTheFirstEntry() async throws {
        try await withFolder { root in
            let tab = FolderTab(directory: root)
            tab.showParent = false
            tab.refresh(showHidden: false)
            try await loaded(tab)
            #expect(!tab.parentSelected && tab.cursorEntry?.name == "folder")
        }
    }

    @Test func archiveOpensAsAFolderAndReturnsToItself() async throws {
        try await withFolder { root in
            let archive = root.appendingPathComponent("files.zip")
            let folder = root.appendingPathComponent("folder")
            try Data("nested".utf8).write(to: folder.appendingPathComponent("nested.txt"))
            try FileOperations.pack([folder], to: archive, format: .zip)
            let model = CommanderModel()
            model.left = PaneState(paths: [folder.path])
            model.right = PaneState(paths: [root.path])
            model.activeLeft = true
            let tab = model.tab
            tab.navigate(root, showHidden: false)
            try await loaded(tab)
            model.open(try #require(tab.visibleEntries.first { $0.name == "files.zip" }))
            for _ in 0..<500 where tab.remote == nil { try await Task.sleep(for: .milliseconds(10)) }
            try await loaded(tab)
            // The listing may report the temporary folder under /private.
            let path = try #require(tab.remote?.archiveURL?.path)
            #expect(path.hasSuffix(archive.path) && tab.parentSelected)
            #expect(tab.visibleEntries.map(\.name) == ["folder"])
            #expect(tab.displayPath(tab.directory) == path && tab.sessionDirectory.lastPathComponent == root.lastPathComponent)
            tab.moveCursor(to: tab.visibleEntries.first?.url)
            #expect(FileCommand.copy.enabled(in: model))
            for command in [FileCommand.move, .rename, .trash, .edit, .folder] { #expect(!command.enabled(in: model)) }
            tab.navigate(try tab.resolveDirectory(path + "/folder"), showHidden: false)
            try await loaded(tab)
            #expect(tab.visibleEntries.map(\.name) == ["nested.txt"])
            tab.navigate(tab.parentDirectory, showHidden: false)
            try await loaded(tab)
            #expect(tab.cursorEntry?.name == "folder")
            tab.navigate(tab.parentDirectory, showHidden: false)
            try await loaded(tab)
            #expect(tab.remote == nil && tab.directory.lastPathComponent == root.lastPathComponent && tab.cursorEntry?.name == "files.zip")
            #expect(tab.back.map(\.lastPathComponent) == ["folder"])
        }
    }

    private func key(_ code: UInt16, _ flags: NSEvent.ModifierFlags = []) throws -> NSEvent {
        try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0,
                                      context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code))
    }

    @Test func tableKeysMoveTheCursorAndMark() async throws {
        try await withFolder { root in
            let model = CommanderModel()
            model.left = PaneState(paths: [root.path])
            model.activeLeft = true
            let tab = model.tab
            tab.refresh(showHidden: false)
            try await loaded(tab)
            let owner = CommanderFileTable(model: model, tab: tab, isLeft: true, snapshot: .init(model: model, tab: tab, isLeft: true))
            let coordinator = owner.makeCoordinator()
            coordinator.entries = tab.visibleEntries
            coordinator.hasParent = true
            let table = FileListTable(frame: NSRect(x: 0, y: 0, width: 300, height: 400))
            table.addTableColumn(NSTableColumn(identifier: .init("name")))
            table.allowsMultipleSelection = false
            table.delegate = coordinator
            table.dataSource = coordinator
            table.onMove = { coordinator.markWhileMoving(from: $0, to: $1, toEdge: $2) }
            coordinator.table = table
            table.reloadData()
            table.selectRowIndexes([1], byExtendingSelection: false)
            #expect(model.cursorEntry?.name == "folder")
            table.keyDown(with: try key(125, .shift))
            #expect(model.cursorEntry?.name == "a.txt" && model.selected.map(\.name) == ["folder"])
            table.keyDown(with: try key(119, .shift))
            #expect(model.cursorEntry?.name == "c.txt" && tab.selection.count == 4)
            table.keyDown(with: try key(115))
            #expect(tab.parentSelected && tab.selection.count == 4)
            table.deselectAll(nil)
            #expect(tab.parentSelected && table.selectedRow == 0)
            coordinator.click(row: 2, flags: [])
            #expect(tab.selection.isEmpty)
            coordinator.click(row: 4, flags: .shift)
            #expect(model.selected.map(\.name) == ["a.txt", "b.txt", "c.txt"])
            #expect(coordinator.markedDragItems(row: 3).count == 3 && coordinator.markedDragItems(row: 1).isEmpty)
            coordinator.click(row: 3, flags: .command)
            #expect(model.selected.map(\.name) == ["a.txt", "c.txt"])
        }
    }
}
