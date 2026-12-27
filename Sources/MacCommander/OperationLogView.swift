import AppKit
import CommanderCore
import SwiftUI

struct OperationLog: Identifiable, Codable {
    var id = UUID()
    var date = Date()
    let title: String
    let summary: String
    let details: [String]

    static func load() -> [Self] {
        guard let data = UserDefaults.standard.data(forKey: "operationHistory") else { return [] }
        return (try? JSONDecoder().decode([Self].self, from: data)) ?? []
    }
}

@MainActor extension CommanderModel {
    func recordOperation(_ title: String, report: OperationReport) {
        let summary = (report.cancelled ? "Zastaveno · " : "") +
            "Dokončeno \(report.completed.count), přeskočeno \(report.skipped.count), chyby \(report.failures.count)"
        let details = report.completed.prefix(30).map(\.path) + report.failures.prefix(30).map { $0 }
        recordOperation(title, summary: summary, details: details)
    }

    func recordOperation(_ title: String, summary: String, details: [String] = []) {
        operationHistory = Array(([OperationLog(title: title, summary: summary, details: details)] + OperationLog.load()).prefix(100))
        if let data = try? JSONEncoder().encode(operationHistory) { UserDefaults.standard.set(data, forKey: "operationHistory") }
    }

    func renameWithUndo(_ item: URL, to name: String) {
        guard !busy, item.lastPathComponent != name else { return }
        busy = true
        operationTitle = "Přejmenování"
        Task {
            let result = await Task.detached { Result { try RenameUndo.rename(item, to: name) } }.value
            busy = false
            switch result {
            case .success(let action):
                undoRename = action
                message = "Přejmenováno na \(action.renamed.lastPathComponent)"
                recordOperation("Přejmenování", summary: message, details: [action.original.path, action.renamed.path])
                tab.pendingCursor = action.renamed
                refreshAll()
            case .failure(let error):
                alertMessage = error.localizedDescription
                recordOperation("Přejmenování", summary: "Chyba", details: [item.path, error.localizedDescription])
            }
            runNextTransfer()
        }
    }

    func undoLastRename() {
        guard !busy, let action = undoRename else { return }
        busy = true
        operationTitle = "Vrácení přejmenování"
        Task {
            let result = await Task.detached { Result { try action.revert() } }.value
            busy = false
            switch result {
            case .success:
                undoRename = nil
                message = "Obnoven název \(action.original.lastPathComponent)"
                recordOperation("Vrácení přejmenování", summary: message, details: [action.original.path])
                refreshAll()
            case .failure(let error):
                alertMessage = error.localizedDescription
                recordOperation("Vrácení přejmenování", summary: "Chyba", details: [action.renamed.path, error.localizedDescription])
            }
            runNextTransfer()
        }
    }
}

struct OperationLogView: View {
    let entries: [OperationLog]
    @Environment(\.dismiss) private var dismiss
    @State private var selected: UUID?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Historie operací").font(.title2.bold())
            List(entries, selection: $selected) { entry in
                HStack {
                    VStack(alignment: .leading) {
                        Text(entry.title).fontWeight(.medium)
                        Text(entry.summary).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(entry.date.formatted(date: .numeric, time: .shortened)).foregroundStyle(.secondary)
                }.tag(entry.id)
            }
            if let entry = entries.first(where: { $0.id == selected }), !entry.details.isEmpty {
                ScrollView { Text(entry.details.joined(separator: "\n")).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
                    .frame(height: 110)
            }
            Button("Zavřít") { dismiss() }.keyboardShortcut(.cancelAction).frame(maxWidth: .infinity, alignment: .trailing)
        }.padding(22).frame(width: 710, height: 515)
    }
}
