import AppKit
import CommanderCore
import Observation
import SwiftUI

struct ChecksumRequest: Identifiable {
    let id = UUID()
    let urls: [URL]
}

@MainActor @Observable
final class ChecksumModel {
    let urls: [URL]
    var algorithm: ChecksumAlgorithm = .sha256
    var report = ChecksumReport(algorithm: .sha256)
    var progress = ChecksumProgress()
    var running = false
    var stopping = false
    var expected = ""
    var exportError: String?
    var exportMessage: String?
    @ObservationIgnored private var cancellation: ChecksumCancellation?
    init(urls: [URL]) { self.urls = urls }

    func start() {
        guard !running else { return }
        let control = ChecksumCancellation()
        cancellation = control
        report = ChecksumReport(algorithm: algorithm)
        progress = ChecksumProgress()
        running = true
        stopping = false
        exportError = nil
        exportMessage = nil
        let updates = TransferUpdates()
        let sources = urls
        let algorithm = algorithm
        Task {
            let result = await Task.detached(priority: .utility) { [self] in
                ChecksumService.calculate(sources, algorithm: algorithm, cancellation: control) { value in
                    guard updates.shouldSend() else { return }
                    Task { @MainActor in
                        guard self.cancellation === control else { return }
                        self.progress = value
                    }
                }
            }.value
            guard cancellation === control else { return }
            cancellation = nil
            report = result
            running = false
            stopping = false
        }
    }

    func stop() { if running { stopping = true; cancellation?.cancel() } }

    var verification: (text: String, color: Color)? {
        guard !expected.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        guard let hash = algorithm.normalizedHash(expected) else {
            return ("Zadejte přesně \(algorithm.hexLength) šestnáctkových znaků bez názvu souboru.", .orange)
        }
        guard !running, report.algorithm == algorithm, report.complete, let digest = report.results.first?.digest else {
            return ("Porovnání vyžaduje dokončený výpočet bez chyby.", .secondary)
        }
        return hash == digest ? ("Kontrolní součet souhlasí.", .green) : ("Kontrolní součet NESOUHLASÍ.", .red)
    }

    func save() {
        guard !running, report.complete else { return }
        let panel = NSSavePanel()
        panel.title = "Uložit kontrolní součty"
        panel.message = "Export používá absolutní cesty. Zvolte nový název; existující soubor se nepřepíše."
        panel.nameFieldStringValue = report.algorithm.manifestName
        panel.directoryURL = urls.first?.deletingLastPathComponent()
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try ChecksumService.export(report, to: url)
            exportError = nil
            exportMessage = "Uloženo: \(url.path)"
        } catch { exportMessage = nil; exportError = error.localizedDescription }
    }
}

struct ChecksumView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var model: ChecksumModel
    init(urls: [URL]) { _model = State(initialValue: ChecksumModel(urls: urls)) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Kontrolní součty").font(.title2.bold())
                Spacer()
                Picker("Algoritmus", selection: $model.algorithm) {
                    ForEach(ChecksumAlgorithm.allCases, id: \.self) { Text($0.title).tag($0) }
                }.frame(width: 210).disabled(model.running)
            }
            if model.running {
                HStack {
                    Text(model.stopping ? "Zastavuji…" : "Počítám \(model.progress.processedFiles) / \(model.urls.count) souborů…")
                    Spacer()
                    Button("Zastavit", action: model.stop).disabled(model.stopping)
                }
                ProgressView(value: Double(min(model.progress.bytesRead, model.progress.totalBytes)), total: Double(max(1, model.progress.totalBytes)))
                Text(model.progress.currentPath).font(.caption).lineLimit(1).truncationMode(.middle)
            } else {
                Label(model.report.cancelled ? "Zastaveno – neúplné výsledky" : (model.report.complete ? "Dokončeno · soubory: \(model.report.results.count)" : "Výpočet obsahuje chyby"),
                      systemImage: model.report.complete ? "checkmark.circle" : "exclamationmark.triangle")
                    .foregroundStyle(model.report.complete ? Color.green : Color.orange)
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    ForEach(model.report.results, id: \.url) { result in
                        VStack(alignment: .leading, spacing: 5) {
                            Text(result.url.path).font(.caption).foregroundStyle(.secondary)
                            if let digest = result.digest {
                                Text(digest.count > 64 ? String(digest.prefix(64)) + "\n" + String(digest.dropFirst(64)) : digest)
                                    .font(.system(.body, design: .monospaced)).fixedSize(horizontal: true, vertical: true)
                            } else {
                                Text(result.error ?? "Neznámá chyba").foregroundStyle(.red)
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }
                }.textSelection(.enabled).padding(10)
            }.background(.background).overlay { RoundedRectangle(cornerRadius: 4).stroke(.quaternary) }
            if model.urls.count == 1 {
                TextField("Očekávaný kontrolní součet (volitelné)", text: $model.expected).textFieldStyle(.roundedBorder)
                    .accessibilityLabel("Očekávaný kontrolní součet")
                if let verification = model.verification { Text(verification.text).font(.caption).foregroundStyle(verification.color) }
            }
            Text("Složky a symbolické odkazy se nepočítají. Export obsahuje absolutní cesty a vyžaduje dokončení všech souborů bez chyb.")
                .font(.caption).foregroundStyle(.secondary)
            if let error = model.exportError { Text(error).font(.caption).foregroundStyle(.red) }
            if let message = model.exportMessage { Text(message).font(.caption).foregroundStyle(.secondary).textSelection(.enabled) }
            HStack {
                Button("Kopírovat součty") {
                    guard let manifest = try? model.report.manifest() else { return }
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(manifest, forType: .string)
                }.disabled(model.running || !model.report.complete)
                Button("Uložit…", action: model.save).disabled(model.running || !model.report.complete)
                Button("Spočítat znovu", action: model.start).disabled(model.running)
                Spacer()
                Button("Zavřít") { model.stop(); dismiss() }.keyboardShortcut(.cancelAction)
            }
        }.padding(22).frame(width: 740, height: 540)
            .onAppear { model.start() }
            .onChange(of: model.algorithm) { _, _ in model.start() }
            .onDisappear { model.stop() }
    }
}

@MainActor extension CommanderModel {
    var canCalculateChecksum: Bool {
        !busy && tab.remote == nil && !selected.isEmpty && selected.allSatisfy { !$0.isDirectory && !$0.isSymbolicLink }
    }
    func calculateChecksum() {
        guard canCalculateChecksum else { return }
        checksumRequest = ChecksumRequest(urls: selected.map(\.url))
    }
}
