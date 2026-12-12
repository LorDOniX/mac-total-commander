import CommanderCore
import Darwin
import SwiftUI

private struct UserCommand: Identifiable, Codable, Sendable {
    var id = UUID()
    var title = ""
    var executable = ""
    var arguments = ""

    func run(in directory: URL, selection: [URL]) throws -> (text: String, status: Int32) {
        guard executable.hasPrefix("/"), !executable.utf8.contains(0), !arguments.utf8.contains(0),
              FileManager.default.isExecutableFile(atPath: executable) else {
            throw CommanderError.message("Zadejte absolutní cestu ke spustitelnému souboru.")
        }
        try Task.checkCancellation()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.currentDirectoryURL = directory
        process.arguments = arguments.split(whereSeparator: \.isNewline).flatMap { argument -> [String] in
            switch argument {
            case "%selection%": selection.map(\.path)
            case "%folder%": [directory.path]
            default: [String(argument)]
            }
        }
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        process.standardInput = FileHandle.nullDevice
        let descriptor = pipe.fileHandleForReading.fileDescriptor
        guard fcntl(descriptor, F_SETFL, O_NONBLOCK) != -1 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }
        try process.run()
        defer { if process.isRunning { process.terminate() } }
        var buffer = [UInt8](repeating: 0, count: 16_384)
        var output = Data()
        let limit = 262_144
        var shortened = false
        while true {
            try Task.checkCancellation()
            let count = buffer.withUnsafeMutableBytes { read(descriptor, $0.baseAddress, $0.count) }
            if count > 0 {
                let accepted = min(count, limit - output.count)
                output.append(contentsOf: buffer.prefix(accepted))
                shortened = shortened || accepted < count
            } else if count == 0 { break }
            else if errno == EAGAIN {
                if !process.isRunning { break }
                Thread.sleep(forTimeInterval: 0.025)
            } else if errno != EINTR {
                throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
            }
        }
        while process.isRunning {
            try Task.checkCancellation()
            Thread.sleep(forTimeInterval: 0.025)
        }
        let text = String(decoding: output, as: UTF8.self) + (shortened ? "\n… výstup zkrácen na 256 KiB" : "")
        return (text, process.terminationStatus)
    }
}

struct UserCommandsView: View {
    let model: CommanderModel
    let directory: URL
    let files: [URL]
    @Environment(\.dismiss) private var dismiss
    @AppStorage("customCommands") private var data = Data()
    @State private var draft = UserCommand()
    @State private var output = ""
    @State private var worker: Task<(text: String, status: Int32), Error>?

    private var commands: [UserCommand] { (try? JSONDecoder().decode([UserCommand].self, from: data)) ?? [] }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Uživatelské příkazy").font(.title2.bold())
            Text(directory.path).foregroundStyle(.secondary).textSelection(.enabled)
            HStack {
                Menu("Uložené příkazy") {
                    ForEach(commands) { command in Button(command.title) { draft = command } }
                }.fixedSize()
                Button("Nový") { draft = UserCommand() }
                Button("Odebrat") {
                    persist(commands.filter { $0.id != draft.id })
                    draft = UserCommand()
                }.disabled(!commands.contains { $0.id == draft.id })
            }.disabled(worker != nil)
            Group {
                TextField("Název příkazu", text: $draft.title)
                TextField("Spustitelný soubor", text: $draft.executable, prompt: Text("/usr/bin/…"))
                Text("Argumenty, jeden na řádek").font(.caption)
                TextEditor(text: $draft.arguments).font(.system(.body, design: .monospaced))
                    .frame(height: 76).accessibilityLabel("Argumenty příkazu")
                Text("Celý argument %selection% zastoupí výběr. %folder% zastoupí otevřenou složku.")
                    .font(.caption).foregroundStyle(.secondary)
            }.disabled(worker != nil)
            ScrollView {
                Text(output).font(.system(.body, design: .monospaced)).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }.frame(maxHeight: .infinity)
            HStack {
                Button("Uložit příkaz") { persist(commands.filter { $0.id != draft.id } + [draft]) }
                    .disabled(draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                              !draft.executable.hasPrefix("/") || worker != nil)
                Spacer()
                if let worker {
                    Button("Zastavit") { worker.cancel() }
                } else {
                    Button("Zavřít") { dismiss() }.keyboardShortcut(.cancelAction)
                    Button("Spustit", action: run).disabled(!draft.executable.hasPrefix("/") || model.busy)
                }
            }
        }.padding(22).frame(width: 710, height: 515).interactiveDismissDisabled(worker != nil)
    }

    private func persist(_ commands: [UserCommand]) {
        if let encoded = try? JSONEncoder().encode(commands) { data = encoded }
    }

    private func run() {
        let command = draft
        let directory = directory
        let files = files
        model.busy = true
        model.operationTitle = "Uživatelský příkaz"
        output = "Příkaz běží…"
        let task = Task.detached(priority: .userInitiated) { try command.run(in: directory, selection: files) }
        worker = task
        Task {
            let summary: String
            switch await task.result {
            case .success(let result):
                summary = "Návratový kód \(result.status)"
                output = summary + "\n\n" + result.text
            case .failure(let error):
                summary = error is CancellationError ? "Příkaz zastaven." : error.localizedDescription
                output = summary
            }
            model.recordOperation("Uživatelský příkaz", summary: summary, details: [directory.path])
            worker = nil
            model.busy = false
            model.refreshAll()
            model.runNextTransfer()
        }
    }
}
