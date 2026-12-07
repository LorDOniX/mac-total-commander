import AppKit
import SwiftUI
@preconcurrency import SwiftTerm

@MainActor @Observable
final class CommanderTerminal: @preconcurrency LocalProcessTerminalViewDelegate {
    private(set) var directory: String
    private(set) var ended = false
    @ObservationIgnored private var started = false
    @ObservationIgnored let view = LocalProcessTerminalView(frame: NSRect(x: 0, y: 0, width: 800, height: 224))

    init(directory: URL) {
        self.directory = directory.path
        view.processDelegate = self
        view.font = .monospacedSystemFont(ofSize: 13, weight: .regular)
        view.nativeBackgroundColor = NSColor(red: 0.06, green: 0.085, blue: 0.13, alpha: 1)
        view.nativeForegroundColor = NSColor(white: 0.92, alpha: 1)
        view.setAccessibilityLabel("Místní terminál")
    }

    func attach() {
        guard let window = view.window else { return }
        if !started {
            started = true
            let shell = ProcessInfo.processInfo.environment["SHELL"].flatMap { path in
                path.hasPrefix("/") && FileManager.default.isExecutableFile(atPath: path) ? path : nil
            } ?? "/bin/zsh"
            let shellName = (shell as NSString).lastPathComponent
            view.startProcess(executable: shell, args: [], execName: "-" + shellName, currentDirectory: directory)
            ended = !view.process.running
        }
        if !ended { window.makeFirstResponder(view) }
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

    func restartTerminal() {
        guard tab.remote == nil else { return }
        terminal = CommanderTerminal(directory: tab.directory)
        terminalVisible = true
    }
}
