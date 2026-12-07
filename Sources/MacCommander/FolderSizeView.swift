import AppKit
import CommanderCore
import Observation
import SwiftUI

struct FolderSizeRequest: Identifiable {
    let id = UUID()
    let roots: [URL]
}

private final class SizeUpdates: @unchecked Sendable {
    private let lock = NSLock()
    private var last = Date.distantPast
    func shouldSend() -> Bool {
        lock.withLock {
            let now = Date()
            guard now.timeIntervalSince(last) >= 0.1 else { return false }
            last = now
            return true
        }
    }
}

@MainActor @Observable
private final class FolderSizeModel {
    let roots: [URL]
    var report = DirectorySizeReport()
    var running = false
    var stopping = false
    @ObservationIgnored private var cancellation: DirectorySizeCancellation?
    init(roots: [URL]) { self.roots = roots }

    func start() {
        guard !running else { return }
        let control = DirectorySizeCancellation()
        cancellation = control
        report = DirectorySizeReport()
        running = true
        stopping = false
        let updates = SizeUpdates()
        let model = self
        let roots = roots
        Task {
            let result = await Task.detached(priority: .utility) {
                DirectorySizeService.measure(roots, cancellation: control) { value in
                    guard updates.shouldSend() else { return }
                    Task { @MainActor in
                        guard model.cancellation === control else { return }
                        model.report = value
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

    func stop() { stopping = true; cancellation?.cancel() }

    var resultText: String {
        let state = report.cancelled ? "Zastaveno – nedokončený součet" : (report.incomplete ? "Neúplný výsledek" : "Dokončeno")
        return (["Velikost vybraných položek", state] + roots.map(\.path) + [
            "Logická velikost: \(DisplayFormat.size(report.logicalBytes, exact: true))",
            "Soubory: \(report.files)", "Složky (včetně kořenů): \(report.directories)",
            "Symbolické odkazy: \(report.symbolicLinks)", "Jiné položky: \(report.otherItems)",
            "Vynechané vnořené svazky: \(report.skippedVolumes)", "Chyby čtení: \(report.unreadableItems) (výpis nejvýše 20 chyb)",
            "Včetně skrytých souborů a balíčků. Odkazy se neprocházejí. Pevné odkazy se počítají za každý název."
        ] + report.errors).joined(separator: "\n")
    }
}

struct FolderSizeView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var model: FolderSizeModel
    init(roots: [URL]) { _model = State(initialValue: FolderSizeModel(roots: roots)) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Velikost vybraných položek").font(.title2.bold())
            ScrollView {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(model.roots, id: \.self) { url in
                        Text(url.path).font(.caption).textSelection(.enabled)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.frame(maxHeight: 65)
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(DisplayFormat.size(model.report.logicalBytes, exact: false)).font(.system(size: 30, weight: .semibold)).monospacedDigit()
                Text(DisplayFormat.size(model.report.logicalBytes, exact: true)).foregroundStyle(.secondary).textSelection(.enabled)
            }
            HStack(spacing: 24) {
                metric("Soubory", model.report.files)
                metric("Složky včetně kořenů", model.report.directories)
                metric("Symbolické odkazy", model.report.symbolicLinks)
            }
            if model.running {
                HStack {
                    ProgressView().controlSize(.small)
                    Text(model.stopping ? "Zastavuji výpočet…" : "Počítám…")
                    Spacer()
                    Button("Zastavit", action: model.stop).disabled(model.stopping)
                }
                Text(model.report.currentPath).font(.caption).lineLimit(1).truncationMode(.middle).help(model.report.currentPath)
            } else {
                Label(model.report.cancelled ? "Zastaveno – nedokončený součet" : (model.report.incomplete ? "Neúplný výsledek" : "Dokončeno"),
                      systemImage: model.report.incomplete ? "exclamationmark.triangle" : "checkmark.circle")
                    .foregroundStyle(model.report.incomplete ? Color.orange : Color.green)
            }
            if model.report.unreadableItems > 0 || model.report.skippedVolumes > 0 || model.report.otherItems > 0 {
                Text("Chyby čtení: \(model.report.unreadableItems) · Vynechané vnořené svazky: \(model.report.skippedVolumes) · Jiné položky: \(model.report.otherItems)")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if !model.report.errors.isEmpty {
                if model.report.unreadableItems > model.report.errors.count {
                    Text("Zobrazeno prvních \(model.report.errors.count) chyb z \(model.report.unreadableItems).")
                        .font(.caption).foregroundStyle(.secondary)
                }
                ScrollView { Text(model.report.errors.joined(separator: "\n")).font(.caption).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
                    .frame(maxHeight: 70)
            }
            Spacer(minLength: 0)
            Text("Logická velikost se může lišit od místa na disku. Včetně skrytých souborů a balíčků. Symbolické odkazy se neprocházejí a vnořené svazky se vynechávají.")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Button("Kopírovat výsledek") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(model.resultText, forType: .string)
                }.disabled(model.running)
                Button("Spočítat znovu", action: model.start).disabled(model.running)
                Spacer()
                Button("Zavřít") { model.stop(); dismiss() }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(22).frame(width: 660, height: 560)
        .onAppear { model.start() }
        .onDisappear { model.stop() }
    }
    private func metric(_ label: String, _ count: Int) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(count.formatted()).font(.title3).monospacedDigit()
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
    }
}

@MainActor extension CommanderModel {
    func calculateSize(_ urls: [URL]? = nil) {
        guard !busy, tab.remote == nil, urls?.allSatisfy(\.isFileURL) != false else { return }
        sizeRequest = FolderSizeRequest(roots: urls ?? (selected.isEmpty ? [tab.directory] : selected.map(\.url)))
    }
}
