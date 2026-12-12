import AppKit
import CommanderCore
import SwiftUI
import UniformTypeIdentifiers

struct FilePartsRequest: Identifiable {
    let id = UUID()
    let source: URL
    let destination: URL
    let combine: Bool
    let suggestedName: String
}

struct FilePartsView: View {
    let model: CommanderModel
    let request: FilePartsRequest
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var partMiB = 64
    @State private var progress = 0.0
    @State private var status = ""
    @State private var worker: Task<Void, Error>?
    @State private var finished = false

    init(model: CommanderModel, request: FilePartsRequest) {
        self.model = model
        self.request = request
        _name = State(initialValue: request.suggestedName)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(request.combine ? "Spojit části souboru" : "Rozdělit soubor").font(.title2.bold())
            LabeledContent("Zdroj", value: request.source.path)
            LabeledContent("Cílový panel", value: request.destination.path)
            TextField(request.combine ? "Název souboru" : "Název složky s částmi", text: $name)
                .disabled(worker != nil)
            if !request.combine {
                TextField("Velikost části (MiB)", value: $partMiB, format: .number).disabled(worker != nil)
            }
            if worker != nil { ProgressView(value: progress) }
            if !status.isEmpty { Text(status).textSelection(.enabled) }
            HStack {
                Spacer()
                if let worker {
                    Button("Zastavit") { worker.cancel() }
                } else {
                    Button("Zavřít") { dismiss() }.keyboardShortcut(.cancelAction)
                    if !finished {
                        Button(request.combine ? "Spojit" : "Rozdělit", action: start)
                            .keyboardShortcut(.defaultAction)
                            .disabled(name.isEmpty || (!request.combine && partMiB <= 0) || model.busy)
                    }
                }
            }
        }
        .padding(22).frame(width: 650)
        .interactiveDismissDisabled(worker != nil)
    }

    private func start() {
        guard !model.busy else { return }
        do { try FileOperations.validateName(name) }
        catch { status = error.localizedDescription; return }
        let partBytes = Int64(partMiB).multipliedReportingOverflow(by: 1_048_576)
        guard request.combine || (partBytes.partialValue > 0 && !partBytes.overflow) else {
            status = "Velikost části je mimo podporovaný rozsah."
            return
        }
        let output = request.destination.appendingPathComponent(name)
        let throttle = TransferUpdates()
        let request = request
        progress = 0
        status = ""
        model.busy = true
        model.operationTitle = request.combine ? "Spojování souboru" : "Dělení souboru"
        let task = Task.detached(priority: .userInitiated) {
            let update: @Sendable (Int64, Int64) -> Void = { completed, total in
                if total > 0, throttle.shouldSend() {
                    Task { @MainActor in
                        if worker != nil { progress = Double(completed) / Double(total) }
                    }
                }
            }
            if request.combine { try FileParts.combine(request.source, to: output, progress: update) }
            else { try FileParts.split(request.source, to: output, partBytes: partBytes.partialValue, progress: update) }
        }
        worker = task
        Task {
            switch await task.result {
            case .success:
                status = "Vytvořeno: \(output.path)"
                finished = true
            case .failure(let error):
                status = error is CancellationError ? "Operace zastavena." : error.localizedDescription
            }
            model.message = status
            model.recordOperation(request.combine ? "Spojení částí" : "Rozdělení souboru", summary: status, details: [request.source.path])
            worker = nil
            model.busy = false
            model.refreshAll()
            model.runNextTransfer()
        }
    }
}

@MainActor extension CommanderModel {
    var canUseFileParts: Bool { !busy && tab.remote == nil && other.current.remote == nil }

    func splitFile() {
        guard canUseFileParts, selected.count == 1, let item = selected.first, !item.isDirectory, !item.isSymbolicLink else { return }
        filePartsRequest = FilePartsRequest(source: item.url, destination: other.current.directory, combine: false,
                                            suggestedName: item.name + ".parts")
    }

    func combineFiles() {
        guard canUseFileParts else { return }
        let manifest: URL
        if selected.count == 1, let item = selected.first, item.name == FileParts.manifestName { manifest = item.url }
        else {
            let picker = NSOpenPanel()
            picker.title = "Vyberte soubor \(FileParts.manifestName)"
            picker.directoryURL = tab.directory
            picker.allowedContentTypes = [.json]
            guard picker.runModal() == .OK, let url = picker.url else { return }
            manifest = url
        }
        let destination = other.current.directory
        Task {
            let result = await Task.detached { Result { try FileParts.readManifest(manifest) } }.value
            switch result {
            case .success(let value):
                filePartsRequest = FilePartsRequest(source: manifest, destination: destination, combine: true,
                                                    suggestedName: value.fileName)
            case .failure(let error): alertMessage = error.localizedDescription
            }
        }
    }
}
