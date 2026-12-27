import AppKit
import CommanderCore
import SwiftUI
@preconcurrency import SwiftTerm

@MainActor @Observable
final class CommanderTerminal: @preconcurrency LocalProcessTerminalViewDelegate {
    private(set) var directory: String
    private(set) var ended = false
    @ObservationIgnored private var started = false
    @ObservationIgnored private let shell: String
    /// A terminal opened by the command line leaves the focus there.
    @ObservationIgnored var takesFocus = true
    @ObservationIgnored let view = LocalProcessTerminalView(frame: NSRect(x: 0, y: 0, width: 800, height: 224))

    init(directory: URL, shell: String? = nil) {
        self.directory = directory.path
        self.shell = shell ?? ProcessInfo.processInfo.environment["SHELL"].flatMap { path in
            path.hasPrefix("/") && FileManager.default.isExecutableFile(atPath: path) ? path : nil
        } ?? "/bin/zsh"
        view.processDelegate = self
        view.font = .monospacedSystemFont(ofSize: 13, weight: .regular)
        view.nativeBackgroundColor = NSColor(red: 0.06, green: 0.085, blue: 0.13, alpha: 1)
        view.nativeForegroundColor = NSColor(white: 0.92, alpha: 1)
        view.setAccessibilityLabel("Místní terminál")
    }

    func attach() {
        guard let window = view.window else { return }
        start()
        if !ended && takesFocus { window.makeFirstResponder(view) }
        takesFocus = true
    }

    private func start() {
        guard !started else { return }
        started = true
        let shellName = (shell as NSString).lastPathComponent
        view.startProcess(executable: shell, args: [], execName: "-" + shellName, currentDirectory: directory)
        ended = !view.process.running
    }

    /// Types the command into the shell, which must be waiting at its prompt.
    func run(_ command: String, in folder: URL) throws {
        try ShellText.check(command)
        try ShellText.check(folder.path)
        guard DirectoryReader.isAvailable(folder) else { throw CommanderError.message("Složka není dostupná: \(folder.path)") }
        let line = "cd \(ShellText.quote(folder.path)) && \(command)\r"
        if started {
            guard !ended, tcgetpgrp(view.process.childfd) == view.process.shellPid else {
                throw CommanderError.message("V terminálu běží jiný program. Počkejte na jeho dokončení nebo ho ukončete.")
            }
        } else {
            // Before the shell starts reading, the system keeps at most 1024 bytes of a line.
            guard line.utf8.count < 1024 else { throw CommanderError.message("Příkaz je příliš dlouhý. Nejprve otevřete terminál.") }
            start()
            guard !ended else { throw CommanderError.message("Terminál se nepodařilo spustit.") }
        }
        view.send(txt: line)
    }

    func stop() { if view.process.running { view.terminate() } }

    func processTerminated(source: TerminalView, exitCode: Int32?) { ended = true }
    func sizeChanged(source: LocalProcessTerminalView, newCols: Int, newRows: Int) {}
    func setTerminalTitle(source: LocalProcessTerminalView, title: String) {}
    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {
        guard let directory, let url = URL(string: directory), url.isFileURL,
              !url.path.isEmpty, url.path.utf8.count <= 4096 else { return }
        self.directory = url.path
    }

    func route(_ event: NSEvent) -> Bool? {
        guard event.window?.firstResponder === view else { return nil }
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if flags == .command {
            switch event.charactersIgnoringModifiers {
            case "c": view.copy(view); return true
            case "v": view.paste(view); return true
            case "a": view.selectAll(nil); return true
            default: return false
            }
        }
        if flags.contains(.command) { return false }
        // Unmodified Return, Backspace and Space also have file-panel menu equivalents.
        view.keyDown(with: event)
        return true
    }
}

struct CommanderTerminalPane: View {
    let model: CommanderModel
    let terminal: CommanderTerminal

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Label("Místní terminál", systemImage: "terminal")
                Text(terminal.directory).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                Spacer()
                if terminal.ended {
                    Text("Relace skončila").foregroundStyle(.secondary)
                    Button("Spustit zde", action: model.restartTerminal).disabled(model.tab.remote != nil)
                }
                Button { model.toggleTerminal() } label: { Image(systemName: "xmark") }
                    .buttonStyle(.plain).help("Skrýt terminál").accessibilityLabel("Skrýt terminál")
            }
            .font(.system(size: 12)).padding(.horizontal, 10).frame(height: 27)
            .background(CommanderStyle.chrome)
            TerminalContent(terminal: terminal).id(ObjectIdentifier(terminal))
        }
        .frame(minHeight: 140, idealHeight: 225)
    }
}

private struct TerminalContent: NSViewRepresentable {
    let terminal: CommanderTerminal

    func makeNSView(context: Context) -> LocalProcessTerminalView {
        DispatchQueue.main.async { terminal.attach() }
        return terminal.view
    }

    func updateNSView(_ view: LocalProcessTerminalView, context: Context) {}
}

extension CommanderModel {
    var canToggleTerminal: Bool { terminalVisible || terminal?.ended == false || tab.remote == nil }

    func toggleTerminal() {
        if terminalVisible {
            terminalVisible = false
            focusRequest += 1
        } else {
            if terminal == nil || terminal?.ended == true { restartTerminal() }
            else { terminalVisible = true }
        }
    }

    func runInTerminal(_ command: String) throws {
        let reused = terminal.flatMap { $0.ended ? nil : $0 }
        let target = reused ?? CommanderTerminal(directory: tab.directory)
        try target.run(command, in: tab.directory)
        if !terminalVisible || reused == nil { target.takesFocus = false }
        terminal = target
        terminalVisible = true
    }

    func restartTerminal() {
        guard tab.remote == nil else { return }
        terminal = CommanderTerminal(directory: tab.directory)
        terminalVisible = true
    }
}
