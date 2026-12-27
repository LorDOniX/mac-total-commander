import AppKit
import CommanderCore
import SwiftUI

struct CommanderCommands: Commands {
    let windows: CommanderWindows
    @FocusedValue(\.commanderWindow) private var focusedModel
    private var model: CommanderModel { focusedModel ?? windows.primary }
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(replacing: .appInfo) {
            Button("About Mac Commander") {
                let app = NSApplication.shared
                app.orderFrontStandardAboutPanel(options: [.applicationIcon: app.applicationIconImage as Any])
            }
        }
        CommandGroup(replacing: .newItem) { fileItems }
        CommandGroup(replacing: .saveItem) {}
        CommandGroup(replacing: .printItem) {}
        CommandMenu("Mark") { markItems }
        CommandGroup(replacing: .toolbar) { viewItems }
        CommandMenu("Go") { goItems }
        CommandMenu("Bookmarks") { bookmarkItems }
        CommandGroup(before: .windowList) {
            Button("Next tab") { model.cycleTab(1) }.keyboardShortcut(.tab, modifiers: [.control])
            Button("Previous tab") { model.cycleTab(-1) }.keyboardShortcut(.tab, modifiers: [.control, .shift])
            Button(model.tab.pinned ? "Unpin tab" : "Pin tab") { model.tab.pinned.toggle() }
            Button("Close tab") { model.closeActiveTab() }
            Button("Switch panel") { model.switchPanel() }
            Divider()
        }
        CommandGroup(replacing: .help) {
            Button("Mac Commander keyboard shortcuts") {
                let keys = FileCommand.allCases.compactMap { command in
                    model.preferences.keyLabel(for: command).map { "\($0) \(command.title)" }
                }.joined(separator: " · ")
                model.alertMessage = keys + "\n\nMezerník označí/odznačí položku, Tab přepne panel, Enter ji otevře, Backspace přejde výše.\n\nZkratky F1–F12 lze upravit ve View → Customize command bar…."
            }
        }
    }

    @ViewBuilder private var fileItems: some View {
        Button("New window") { openWindow(id: "additional-panel", value: windows.newSlot()) }
        Button("New tab") { model.active.addTab(showHidden: model.preferences.showHidden) }.keyboardShortcut("t")
        Button("New file…") { model.newItem(directory: false) }.keyboardShortcut("n")
        Button("New folder…") { model.newItem(directory: true) }.keyboardShortcut("n", modifiers: [.command, .shift])
        Divider()
        Button("Open") { model.openFromMenu() }.keyboardShortcut(.return, modifiers: [])
            .disabled(model.selected.isEmpty && !model.tab.parentSelected)
        Button("Open natively") { model.openNatively() }.keyboardShortcut(.return, modifiers: [.shift]).disabled(model.selected.isEmpty)
        Menu("Open with…") {
            Button("Default application") { model.openNatively() }
            Button("Configured editor") { model.edit() }.disabled(!model.selected.contains { !$0.isDirectory })
            if model.tab.remote == nil {
                ForEach(model.preferences.editors.filter { $0 != model.preferences.editorPath }, id: \.self) { path in
                    Button(URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent) { model.edit(using: path) }
                        .disabled(!model.selected.contains { !$0.isDirectory })
                }
            }
            Button("Choose application…") { model.openWithChosenApplication() }
        }.disabled(model.selected.isEmpty)
        Button("Open in new tab") { model.openSelectedFolder(inNewTab: true) }.keyboardShortcut(.return).disabled(!model.hasSelectedFolder)
        Button("Open in other panel") { model.openSelectedFolder(inNewTab: false) }.keyboardShortcut("o").disabled(!model.hasSelectedFolder)
        Button("Open in both panels") { model.openSelectedInBothPanels() }.keyboardShortcut("o", modifiers: [.command, .shift]).disabled(!model.hasSelectedFolder)
        Button("Reveal in Finder") { model.revealInFinder() }.keyboardShortcut("l", modifiers: [.command, .shift])
        Divider()
        Button("Find…") { model.showSearch = true }.keyboardShortcut("f", modifiers: [.command, .shift]).disabled(model.tab.remote != nil)
        Button(model.terminalVisible ? "Hide Terminal" : "Show Terminal") { model.toggleTerminal() }
            .keyboardShortcut("t", modifiers: [.command, .option]).disabled(!model.canToggleTerminal)
        Button("Pack files…") { model.packArchive() }.keyboardShortcut("i").disabled(!model.canPackArchives)
        Button("Browse archive…") { model.browseArchive() }.disabled(model.selectedArchive == nil)
        Button("Unpack files…") { model.unpackArchive() }.keyboardShortcut("p").disabled(!model.canUnpackArchive)
        Button("Send by email…") { model.composeEmail() }.disabled(!model.canComposeEmail)
        Button("Batch rename…") { model.showBatchRename() }
            .keyboardShortcut(KeyEquivalent("\u{F709}"), modifiers: [.option])
            .disabled(model.busy || model.selected.isEmpty)
        Button("Split…") { model.splitFile() }
            .disabled(!model.canUseFileParts || model.selected.count != 1 || model.selected.first?.isDirectory == true)
        Button("Combine…") { model.combineFiles() }.disabled(!model.canUseFileParts)
        Divider()
        Button("Properties") { model.showProperties() }.keyboardShortcut(.return, modifiers: [.option]).disabled(model.selected.count != 1)
        Button("Calculate checksum…") { model.calculateChecksum() }.disabled(!model.canCalculateChecksum)
        Button("Verify checksum manifest…") { model.chooseChecksumManifest() }.disabled(model.busy || model.manifestRequest != nil)
        Button("Change permissions…") { model.changeMetadata(.permissions) }.disabled(!model.canChangeFileMetadata)
        Button("Change date…") { model.changeMetadata(.dates) }.disabled(!model.canChangeFileMetadata)
        Divider()
        Menu("File operations") {
            Button("Undo last rename") { model.undoLastRename() }.disabled(model.busy || model.undoRename == nil)
            Button(model.preferences.menuLabel("Preview", for: .preview)) { model.preview() }.disabled(model.cursorEntry == nil)
            Button(model.preferences.menuLabel("Edit", for: .edit)) { model.edit() }.disabled(!model.selected.contains { !$0.isDirectory })
            Button(model.preferences.menuLabel("Rename…", for: .rename)) { model.rename() }.keyboardShortcut("r").disabled(model.busy || model.cursorEntry == nil)
            Button(model.preferences.menuLabel("Copy…", for: .copy)) { model.transfer(.copy) }.disabled(!model.canTransferSelection || model.selected.isEmpty)
            Button(model.preferences.menuLabel("Move…", for: .move)) { model.transfer(.move) }.disabled(!model.canTransferSelection || model.selected.isEmpty)
            Button(model.preferences.menuLabel("Move to Trash…", for: .trash)) { model.trash() }.keyboardShortcut(.delete).disabled(model.busy || model.selected.isEmpty)
            Button(model.preferences.menuLabel("Refresh", for: .refresh)) { model.refreshAll() }.keyboardShortcut("r", modifiers: [.command, .shift])
        }
        Button("Operation history…") { model.operationHistory = OperationLog.load(); model.showOperationHistory = true }
        Button("User commands…") { model.showUserCommands = true }.disabled(model.busy || model.tab.remote != nil)
        Button("Download cloud files…") { model.downloadCloudFiles() }.disabled(!model.canDownloadCloudFiles)
        Menu("Transfer queue") {
            Button("Open transfer manager") { openWindow.showQueue(for: model) }
                .keyboardShortcut("j", modifiers: [.command, .shift])
            Button(model.transferPausedAt == nil ? "Pause current transfer" : "Resume current transfer") {
                model.toggleActiveTransferPause()
            }.disabled(model.activeTransfer == nil || model.transferStopping)
            Divider()
            Toggle("Pause next batches", isOn: Binding(get: { model.transferQueuePaused }, set: { paused in
                if paused { model.transferQueuePaused = true } else { model.resumeTransfers() }
            }))
            Button("Stop all transfers") { model.stopAllTransfers() }
                .disabled(model.activeTransfer == nil && model.transferQueue.isEmpty)
            Button("Clear transfer results") { model.transferHistory = [] }.disabled(model.transferHistory.isEmpty)
        }
        Button("Close tab") { model.closeActiveTab() }.keyboardShortcut("w")
        Button(model.preferences.menuLabel("Close window", for: .close)) { model.closeMainWindow() }.disabled(model.busy)
    }

    @ViewBuilder private var markItems: some View {
        Button("Mark/unmark") { model.toggleMark() }.keyboardShortcut(.space, modifiers: []).disabled(model.tab.visibleEntries.isEmpty || model.tab.parentSelected)
        Button("Mark files…") { model.markByPattern(select: true) }.keyboardShortcut("+", modifiers: [])
        Button("Unmark files…") { model.markByPattern(select: false) }.keyboardShortcut("-", modifiers: [])
        Button("Mark all") { model.markAll() }.keyboardShortcut("a")
        Button("Unmark all") { model.unmarkAll() }.keyboardShortcut("a", modifiers: [.command, .shift])
        Button("Mark extension") { model.markExtension() }.disabled(model.cursorEntry == nil || model.cursorEntry?.isDirectory == true)
        Button("Invert selection") { model.invertSelection() }.keyboardShortcut("*", modifiers: [])
        Button("Restore selection") { model.tab.restoreSelection() }.disabled(model.tab.savedSelection.isEmpty)
        Divider()
        Button("Copy file(s)") { model.copyFiles() }.keyboardShortcut("c")
        Button("Copy name(s)") { model.copyNames() }.keyboardShortcut("c", modifiers: [.command, .option]).disabled(model.selected.isEmpty)
        Button("Copy basename(s)") { model.copyNames(baseName: true) }.keyboardShortcut("c", modifiers: [.command, .option, .shift]).disabled(model.selected.isEmpty)
        Button("Copy path(s)") { model.copyPaths() }.keyboardShortcut("c", modifiers: [.command, .shift]).disabled(model.selected.isEmpty)
        Button("Paste file(s)") { model.pasteFiles() }.keyboardShortcut("v").disabled(!model.canAddTransfer)
        Divider()
        Button("Compare folders") { model.compareFolders() }.disabled(!model.canCompareFolders)
        Button("Synchronize folders…") { model.showFolderSync = true }.disabled(!model.canCompareFolders)
        Button("Merge folders…") { model.mergeFolders() }.disabled(!model.canMergeFolders)
    }

    @ViewBuilder private var viewItems: some View {
        Button("Swap folders") { model.swapPanels() }.keyboardShortcut("u")
        Button("Set same folder") { model.syncOtherPanel() }.keyboardShortcut("=", modifiers: [.command])
        Divider()
        Toggle("Show folders first", isOn: Bindable(model).preferences.foldersFirst)
        Toggle("Show hidden files", isOn: Bindable(model).preferences.showHidden).keyboardShortcut(".", modifiers: [.command, .shift])
        Toggle("Show parent folder", isOn: Bindable(model).preferences.showParent)
        Toggle("Show tree view", isOn: Binding(get: { model.tab.folderTreeVisible }, set: { model.tab.folderTreeVisible = $0 }))
            .keyboardShortcut("j")
        Toggle("Files in subfolders", isOn: Binding(get: { model.tab.recursiveFiles }, set: { enabled in
            if enabled != model.tab.recursiveFiles { model.toggleRecursiveFiles() }
        })).keyboardShortcut("b", modifiers: [.command, .option])
        Toggle("Single panel view", isOn: Bindable(model).singlePanel)
        Toggle("Quick view", isOn: Binding(get: { model.quickView }, set: { _ in model.toggleQuickView() }))
            .keyboardShortcut("q", modifiers: [.control])
        Button(model.tab.iconView && !model.tab.recursiveFiles ? "Show list view" : "Show icon view") {
            model.setIconView(!model.tab.iconView || model.tab.recursiveFiles)
        }
        Divider()
        sortItem("Sort by Name", .name, "\u{F706}")
        sortItem("Sort by Extension", .fileExtension, "\u{F707}")
        sortItem("Sort by Date", .modified, "\u{F708}")
        sortItem("Sort by Size", .size, "\u{F709}")
        sortItem("Sort by Permissions", .permissions, "\u{F70A}")
        sortItem("Sort by Owner", .owner, "\u{F70B}")
        sortItem("Sort by Group", .group, "\u{F70C}")
        Button("Reverse order") { model.tab.ascending.toggle() }
        Divider()
        Menu("Show/Hide columns") {
            Toggle("Name", isOn: .constant(true)).disabled(true)
            columnItem("Extension", "fileExtension")
            columnItem("Size", "size")
            Toggle("Folder size", isOn: Bindable(model).preferences.showFolderSizes)
            columnItem("Date", "modified")
            columnItem("Permissions", "permissions")
            Toggle("Owner", isOn: Bindable(model).preferences.showOwnerColumn)
            Toggle("Group", isOn: Bindable(model).preferences.showGroupColumn)
        }
        Toggle("Auto-size columns", isOn: Bindable(model).preferences.autoSizeColumns)
        Button("Calculate size…") { model.calculateSize() }
            .keyboardShortcut("i", modifiers: [.command, .shift]).disabled(model.busy)
        Divider()
        Button(model.preferences.showToolbar ? "Hide toolbar" : "Show toolbar") { model.preferences.showToolbar.toggle() }
        Button(model.preferences.showStatusBar ? "Hide status bar" : "Show status bar") { model.preferences.showStatusBar.toggle() }
        Button(model.preferences.showCommandBar ? "Hide command bar" : "Show command bar") { model.preferences.showCommandBar.toggle() }
        Button(model.preferences.showCommandLine ? "Hide command line" : "Show command line") { model.preferences.showCommandLine.toggle() }
        Button("Go to command line") { model.focusCommandLine() }.keyboardShortcut("e")
        Button("Customize command bar…") { model.showCommandBarEditor = true }
    }

    private func sortItem(_ title: String, _ field: SortField, _ key: Character) -> some View {
        Toggle(title, isOn: Binding(get: { model.tab.sort == field }, set: { _ in model.selectSort(field) }))
            .keyboardShortcut(KeyEquivalent(key))
    }

    private func columnItem(_ title: String, _ identifier: String) -> some View {
        Toggle(title, isOn: Binding(get: { !model.preferences.hiddenColumns.contains(identifier) }, set: { visible in
            if visible { model.preferences.hiddenColumns.removeAll { $0 == identifier } }
            else if !model.preferences.hiddenColumns.contains(identifier) { model.preferences.hiddenColumns.append(identifier) }
        }))
    }

    @ViewBuilder private var goItems: some View {
        Button("Go back") { model.tab.goBack(showHidden: model.preferences.showHidden) }.keyboardShortcut("[").disabled(model.tab.back.isEmpty)
        Button("Go forward") { model.tab.goForward(showHidden: model.preferences.showHidden) }.keyboardShortcut("]").disabled(model.tab.forward.isEmpty)
        Divider()
        Button("Go to parent") { model.goParent(.current) }.keyboardShortcut(.delete, modifiers: []).disabled(!model.tab.hasParentDirectory)
        Button("Go to parent in other panel") { model.goParent(.other) }.keyboardShortcut(.delete, modifiers: [.command, .option])
        Button("Go to parent in both panels") { model.goParent(.both) }.keyboardShortcut(.delete, modifiers: [.command, .option, .shift])
        Button("Go to root") { model.tab.navigate(model.tab.remote?.url("/") ?? URL(fileURLWithPath: "/"), showHidden: model.preferences.showHidden) }.keyboardShortcut(.delete, modifiers: [.shift])
        Button("Go home") { model.tab.navigate(FileManager.default.homeDirectoryForCurrentUser, showHidden: model.preferences.showHidden) }
        Divider()
        Button("Change current location") { model.pathFocusRequest += 1 }.keyboardShortcut("g")
        Button("Edit path") { model.pathFocusRequest += 1 }.keyboardShortcut("l")
        Button("Connect to server…") { model.showServers = true }.keyboardShortcut("k").disabled(model.busy)
        Button("Show open connections…") { model.showServers = true }.keyboardShortcut("k", modifiers: [.command, .shift])
        Button("Disconnect") { model.disconnect(model.tab) }.disabled(model.busy || model.tab.remote == nil || model.tab.remote?.archiveURL != nil)
        Button("Remote file edits…") { model.showRemoteEdits = true }.disabled(model.remoteEdits.isEmpty)
        Divider()
        Menu("Quick lists") {
            Menu("Recent folders") {
                ForEach(Array(Set(model.tab.back + model.tab.forward)).sorted(by: { $0.path < $1.path }), id: \.self) { url in
                    Button(url.path) { model.tab.navigate(url, showHidden: model.preferences.showHidden) }
                }
            }.disabled(model.tab.back.isEmpty && model.tab.forward.isEmpty)
            Menu("Open tabs") {
                ForEach(model.active.tabs) { tab in
                    Button(tab.directory.path) { model.active.selectedID = tab.id; model.focusRequest += 1 }
                }
            }
            Menu("Bookmarks") { FavoriteLocationsList(model: model) }
        }
        Divider()
        Button("SMB shares…") { model.sourceManager = .smb }.disabled(model.busy)
        Button("Bonjour services…") { model.sourceManager = .bonjour }.disabled(model.busy)
        Button("Android…") { model.sourceManager = .android }.disabled(model.busy)
        Button("Cloud storage…") { model.sourceManager = .cloud }
        Button("Connect external provider…") { model.sourceManager = .provider }.disabled(model.busy)
        Divider()
        ForEach(FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: nil, options: [.skipHiddenVolumes]) ?? [], id: \.self) { url in
            Button(url.lastPathComponent.isEmpty ? "/" : url.lastPathComponent) { model.openFavorite(url.path) }
        }
    }

    @ViewBuilder private var bookmarkItems: some View {
        Button("Add bookmark…") { model.addBookmark() }.keyboardShortcut("b")
        Button("Edit bookmarks…") { model.showBookmarks = true }
        Button("Explore bookmarks") { model.showBookmarks = true }.keyboardShortcut("b", modifiers: [.command, .shift])
        Button(model.isCurrentFavorite ? "Remove current bookmark" : "Bookmark current folder") { model.toggleFavorite() }.keyboardShortcut("d")
        Divider()
        Button("Edit credentials…") { model.showServers = true }.keyboardShortcut("k", modifiers: [.command, .option])
        Divider()
        FavoriteLocationsList(model: model)
    }
}

/// SwiftUI inserts custom menus after View. Put the reference categories in their visual order,
/// while retaining the standard Window and Help menus.
@MainActor enum CommanderMenuOrder {
    static func apply() {
        guard let menu = NSApp.mainMenu else { return }
        if !menu.items.contains(where: { $0.title == "Edit" || $0.submenu?.title == "Edit" }) {
            // First-responder targets keep standard text shortcuts available in modal AppKit dialogs.
            let edit = NSMenu(title: "Edit")
            let definitions: [(String, String, String, NSEvent.ModifierFlags)] = [
                ("Undo", "undo:", "z", .command), ("Redo", "redo:", "z", [.command, .shift]),
                ("", "", "", []),
                ("Cut", "cut:", "x", .command), ("Copy", "copy:", "c", .command),
                ("Paste", "paste:", "v", .command), ("Delete", "delete:", "", []),
                ("", "", "", []), ("Select All", "selectAll:", "a", .command)
            ]
            for (title, action, key, modifiers) in definitions {
                if title.isEmpty { edit.addItem(.separator()); continue }
                let item = NSMenuItem(title: title, action: NSSelectorFromString(action), keyEquivalent: key)
                item.keyEquivalentModifierMask = modifiers
                item.target = nil
                edit.addItem(item)
            }
            let root = NSMenuItem(title: "Edit", action: nil, keyEquivalent: "")
            root.submenu = edit
            menu.addItem(root)
        }
        // View has to stay before Mark, SwiftUI empties a standard menu that is out of its order.
        let titles = ["File", "View", "Mark", "Go", "Bookmarks", "Edit"]
        let items = titles.compactMap { title in menu.items.first { $0.title == title || $0.submenu?.title == title } }
        guard items.count == titles.count else { return }
        if Array(menu.items.dropFirst().prefix(items.count)).elementsEqual(items, by: { $0 === $1 }) { return }
        for item in items { menu.removeItem(item) }
        for (index, item) in items.enumerated() { menu.insertItem(item, at: index + 1) }
    }
}
