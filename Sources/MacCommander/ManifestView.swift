import AppKit
import CommanderCore
import SwiftUI

struct ManifestRequest: Identifiable {
    let id = UUID()
    let url: URL
}

@MainActor extension CommanderModel {
    func chooseChecksumManifest() {
        guard !busy, manifestRequest == nil else { return }
        let panel = NSOpenPanel()
        panel.title = "Vybrat manifest kontrolních součtů"
        panel.prompt = "Načíst"
        panel.directoryURL = tab.directory
        guard panel.runModal() == .OK, let url = panel.url else { return }
        manifestRequest = ManifestRequest(url: url)
    }
}

struct ManifestView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var manifest: ChecksumManifest?
    @State private var verification: ChecksumManifest.Verification?
    @State private var progress = ChecksumProgress()
    @State private var loadError: String?
    @State private var cancellation: ChecksumCancellation?
    @State private var stopping = false
    let url: URL

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Ověření kontrolních součtů").font(.title2.bold())
                Spacer()
                if let manifest { Text(manifest.algorithm.title).font(.headline) }
            }
            Text(url.path).font(.caption).textSelection(.enabled)
            if let error = loadError { Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.red) }
            if let manifest {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        ForEach(manifest.entries) { entry in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(entry.url.path).textSelection(.enabled)
                                status(for: entry)
                            }
                            Divider()
                        }
                    }.padding(10).frame(maxWidth: .infinity, alignment: .leading)
                }.background(.background).overlay { RoundedRectangle(cornerRadius: 4).stroke(.quaternary) }
                summary(manifest)
            } else {
                Spacer()
            }
            if cancellation != nil {
                if progress.totalBytes > 0 {
                    ProgressView(value: Double(min(progress.bytesRead, progress.totalBytes)), total: Double(progress.totalBytes))
                }
                Text(progress.currentPath).font(.caption).lineLimit(1).truncationMode(.middle)
            }
            HStack {
                if cancellation != nil {
                    if progress.totalBytes == 0 { ProgressView().controlSize(.small) }
                    Text(stopping ? "Zastavuji…" : (manifest == nil ? "Načítám manifest…" : "Ověřuji soubory…"))
                    if manifest != nil {
                        Button("Zastavit") { stopping = true; cancellation?.cancel() }.disabled(stopping)
                    }
                } else if manifest != nil {
                    Button(verification == nil ? "Ověřit soubory" : "Ověřit znovu", action: verify)
                }
                Spacer()
                Button("Zavřít") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(22).frame(width: 740, height: 540)
        .task {
            let control = ChecksumCancellation()
            cancellation = control
            let result = await Task.detached(priority: .utility) { [url] in
                Result { try ChecksumManifest.load(url, cancellation: control) }
            }.value
            guard cancellation === control else { return }
            cancellation = nil
            switch result {
            case .success(let loaded): manifest = loaded
            case .failure(let error): loadError = error.localizedDescription
            }
        }
        .onDisappear {
            cancellation?.cancel()
            cancellation = nil
        }
    }

    @ViewBuilder private func status(for entry: ChecksumManifest.Entry) -> some View {
        Group {
            switch verification?.statuses[entry.id] ?? .unchecked {
            case .match: Label("Souhlasí", systemImage: "checkmark.circle").foregroundStyle(.green)
            case .mismatch(let actual):
                Label("Nesouhlasí", systemImage: "xmark.circle").foregroundStyle(.red)
                    .help("Očekáváno: \(entry.expected)\nVypočteno: \(actual)")
            case .readError(let error): Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
            case .unchecked: Text("Neověřeno").foregroundStyle(.secondary)
            }
        }.font(.caption)
    }

    private func summary(_ manifest: ChecksumManifest) -> some View {
        let statuses = verification?.statuses.values
        let matches = statuses?.count(where: { if case .match = $0 { return true }; return false }) ?? 0
        let mismatches = statuses?.count(where: { if case .mismatch = $0 { return true }; return false }) ?? 0
        let errors = (statuses?.count ?? 0) - matches - mismatches
        return Group {
            if let verification {
                Text("Shoda \(matches) · Neshoda \(mismatches) · Chyby čtení \(errors) · Neověřeno \(manifest.entries.count - verification.statuses.count)")
                if verification.cancelled { Text("Ověření zastaveno").foregroundStyle(.orange) }
            } else {
                Text("Položky: \(manifest.entries.count). Tlačítko Ověřit soubory přečte soubory z uvedených cest.")
            }
        }.font(.callout)
    }

    private func verify() {
        guard let manifest, cancellation == nil else { return }
        let control = ChecksumCancellation()
        let updates = TransferUpdates()
        cancellation = control
        verification = nil
        progress = ChecksumProgress()
        stopping = false
        Task {
            let result = await Task.detached(priority: .utility) {
                manifest.verify(cancellation: control) { value in
                    guard updates.shouldSend() else { return }
                    Task { @MainActor in
                        guard cancellation === control else { return }
                        progress = value
                    }
                }
            }.value
            guard cancellation === control else { return }
            verification = result
            cancellation = nil
        }
    }
}
