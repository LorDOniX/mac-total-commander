import CommanderCore
import SwiftUI

struct SearchView: View {
    let root: URL
    let reveal: (URL) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var includeHidden = false
    @State private var results: [FileEntry] = []
    @State private var task: Task<SearchReport, Error>?
    @State private var generation = UUID()
    @State private var searching = false
    @State private var status = "Hledá podle části názvu včetně podsložek."

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("Hledat soubory", systemImage: "magnifyingglass").font(.title2.bold())
                Spacer()
                Button("Zavřít") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            Text(root.path).font(.system(.caption, design: .monospaced)).foregroundStyle(.secondary).textSelection(.enabled)
            HStack {
                TextField("Část názvu souboru nebo složky", text: $query).textFieldStyle(.roundedBorder).onSubmit(startSearch)
                Toggle("Skryté", isOn: $includeHidden).toggleStyle(.checkbox)
                if searching {
                    Button("Zastavit") { stopSearch() }
                } else {
                    Button("Hledat", action: startSearch).buttonStyle(.borderedProminent).disabled(query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            List(results) { item in
                HStack(spacing: 10) {
                    FileIcon(item: item, size: 24)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.name).fontWeight(.medium)
                        Text(item.url.deletingLastPathComponent().path).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer()
                    Button("Přejít") { reveal(item.url) }
                }.padding(.vertical, 3)
            }.listStyle(.bordered)
            HStack {
                if searching { ProgressView().controlSize(.small) }
                Text(status).font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(22).frame(width: 780, height: 560)
        .onDisappear { stopSearch() }
    }

    private func startSearch() {
        guard !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        task?.cancel()
        let token = UUID()
        generation = token
        results = []
        searching = true
        status = "Prohledávání…"
        let searchRoot = root, text = query, hidden = includeHidden
        let worker = Task.detached(priority: .userInitiated) {
            try SearchService.search(in: searchRoot, query: text, showHidden: hidden)
        }
        task = worker
        Task { @MainActor in
            do {
                let report = try await worker.value
                guard generation == token else { return }
                results = DirectoryReader.sorted(report.matches, by: .name, ascending: true)
                status = "Nalezeno: \(results.count)" + (report.reachedLimit ? " · Dosažen limit 2 000, upřesněte název." : "") +
                    (report.skippedDirectories > 0 ? " · Nepřístupné položky: \(report.skippedDirectories)" : "")
            } catch {
                guard generation == token else { return }
                status = error is CancellationError ? "Hledání zastaveno." : error.localizedDescription
            }
            searching = false
            task = nil
        }
    }

    private func stopSearch() {
        task?.cancel()
        task = nil
        generation = UUID()
        searching = false
        status = "Hledání zastaveno."
    }
}
