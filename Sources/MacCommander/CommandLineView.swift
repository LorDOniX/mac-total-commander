import AppKit
import CommanderCore
import SwiftUI

/// History stays in memory only, a command may contain a password.
struct CommandHistory {
    private(set) var commands: [String] = []
    private var position = 0

    mutating func add(_ command: String) {
        commands.removeAll { $0 == command }
        commands.append(command)
        if commands.count > 50 { commands.removeFirst() }
        position = commands.count
    }

    /// Past the newest command the line is empty again.
    mutating func move(_ step: Int) -> String? {
        guard !commands.isEmpty else { return nil }
        position = min(max(position + step, 0), commands.count)
        return position == commands.count ? "" : commands[position]
    }
}

struct CommandLineView: View {
    @Bindable var model: CommanderModel
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 6) {
            Text(model.tab.displayPath(model.tab.directory) + ">").lineLimit(1).truncationMode(.head)
                .foregroundStyle(.secondary).frame(maxWidth: 420, alignment: .trailing).fixedSize(horizontal: true, vertical: false)
            TextField("Příkaz", text: $model.commandText, prompt: Text(verbatim: ""))
                .textFieldStyle(.plain).focused($focused)
                .padding(.horizontal, 4).frame(height: 21).background(.white)
                .overlay(Rectangle().strokeBorder(CommanderStyle.border))
                .onSubmit { model.runCommandLine() }
                .onExitCommand { model.commandText = ""; model.focusRequest += 1 }
                .help("Enter spustí příkaz v terminálu, Esc ho smaže, šipky procházejí historii.")
                .accessibilityLabel("Příkazový řádek")
        }
        .font(.system(size: 12, design: .monospaced)).padding(.horizontal, 6).frame(height: 27)
        .onChange(of: focused) { _, value in model.commandLineFocused = value }
        .onChange(of: model.commandFocusRequest) { _, _ in
            // The same shortcut returns to the panel and keeps the text.
            if focused { model.focusRequest += 1; return }
            focused = true
            DispatchQueue.main.async { (NSApp.keyWindow?.firstResponder as? NSTextView)?.moveToEndOfDocument(nil) }
        }
        .onDisappear { model.commandLineFocused = false }
    }
}

@MainActor extension CommanderModel {
    func focusCommandLine() {
        guard preferences.showCommandLine else {
            preferences.showCommandLine = true
            // The field has to exist before it can take the focus.
            DispatchQueue.main.async { self.commandFocusRequest += 1 }
            return
        }
        commandFocusRequest += 1
    }

    func runCommandLine() {
        let command = commandText.trimmingCharacters(in: .whitespaces)
        guard !command.isEmpty else { focusRequest += 1; return }
        do {
            if let path = ShellText.changeDirectory(command) {
                try changeDirectory(path)
                focusRequest += 1
            } else {
                guard tab.remote == nil else { throw CommanderError.message("Příkazy lze spouštět jen v místní složce.") }
                try runInTerminal(command)
            }
            commandHistory.add(command)
            commandText = ""
        } catch { alertMessage = error.localizedDescription }
    }

    private func changeDirectory(_ path: String) throws {
        let hidden = preferences.showHidden
        switch path {
        case "-": tab.goBack(showHidden: hidden)
        case "..": if tab.hasParentDirectory { tab.navigate(tab.parentDirectory, showHidden: hidden) }
        case "~" where tab.remote != nil && tab.remote?.archiveURL == nil: tab.navigate(try tab.resolveDirectory("/"), showHidden: hidden)
        default: tab.navigate(try tab.resolveDirectory(path), showHidden: hidden)
        }
    }

    func browseCommandHistory(_ step: Int) {
        if let command = commandHistory.move(step) { commandText = command }
    }

    enum CommandLineInsertion { case name, path, folder }

    func insertIntoCommandLine(_ insertion: CommandLineInsertion) {
        let folder = tab.displayPath(tab.directory)
        let text = switch insertion {
        case .folder: folder
        case .name: cursorEntry.map { tab.recursiveFiles ? tab.displayPath($0.url) : $0.name } ?? ".."
        case .path: cursorEntry.map { tab.displayPath($0.url) } ?? folder
        }
        do { try ShellText.check(text) } catch { alertMessage = error.localizedDescription; return }
        preferences.showCommandLine = true
        commandText += (commandText.isEmpty || commandText.hasSuffix(" ") ? "" : " ") + ShellText.quote(text) + " "
    }
}
