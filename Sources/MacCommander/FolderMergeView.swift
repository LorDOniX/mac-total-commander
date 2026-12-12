import CommanderCore
import SwiftUI

struct FolderMergeRequest: Identifiable {
    let id = UUID()
    let source: URL
    let target: URL
}

struct FolderMergeView: View {
    let model: CommanderModel
    let request: FolderMergeRequest
    @Environment(\.dismiss) private var dismiss
    @State private var plan: FolderMergePlan?
    @State private var error: String?
    @State private var collision: TransferCollision = .ask

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Sloučit složky").font(.title2.bold())
            LabeledContent("Zdroj", value: request.source.path)
            LabeledContent("Cíl", value: request.target.path)
            if let plan {
                List(plan.rows) { row in
                    HStack {
                        Text(row.relativePath).lineLimit(1).truncationMode(.middle).help(row.relativePath)
                        Spacer()
                        Text(row.kind.rawValue).foregroundStyle(row.kind == .conflict ? Color.orange : .secondary)
                    }
                }
                .overlay {
                    if plan.batches.isEmpty { Text("Ve zdrojové složce nejsou položky ke kopírování.").foregroundStyle(.secondary) }
                }
                Picker("Při kolizi", selection: $collision) {
                    Text("Zeptat se").tag(TransferCollision.ask)
                    Text("Přeskočit").tag(TransferCollision.skip)
                    Text("Ponechat obě položky").tag(TransferCollision.keepBoth)
                }
                Text("Obsah se kopíruje do cíle po jednotlivých položkách. Stejnojmenné složky se projdou do hloubky.")
                    .font(.caption).foregroundStyle(.secondary)
            } else if let error {
                Text(error).foregroundStyle(.secondary)
                Spacer()
            } else {
                ProgressView("Připravuji náhled…").frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            HStack {
                Spacer()
                Button("Zavřít") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Zařadit sloučení") {
                    guard let plan else { return }
                    model.enqueueMerge(plan, collision: collision)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(plan?.batches.isEmpty != false || !model.canAddTransfer)
            }
        }
        .padding(22).frame(width: 710, height: 520)
        .task {
            let source = request.source
            let target = request.target
            let worker = Task.detached(priority: .userInitiated) { try FolderMergePlan.read(source: source, target: target) }
            let result = await withTaskCancellationHandler { await worker.result } onCancel: { worker.cancel() }
            guard !Task.isCancelled else { return }
            switch result {
            case .success(let value): plan = value
            case .failure(let failure): error = failure.localizedDescription
            }
        }
    }
}

@MainActor extension CommanderModel {
    var canMergeFolders: Bool {
        canAddTransfer && tab.remote == nil && other.current.remote == nil && tab.directory.path != other.current.directory.path
    }

    func mergeFolders() {
        guard canMergeFolders else { return }
        mergeRequest = FolderMergeRequest(source: tab.directory, target: other.current.directory)
    }
}
