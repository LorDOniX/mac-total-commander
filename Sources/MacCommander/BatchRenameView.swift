import CommanderCore
import SwiftUI

struct BatchRenameRequest: Identifiable {
    let id = UUID()
    let items: [FileEntry]
}

extension CommanderModel {
    func showBatchRename() {
        guard !busy, tab.remote == nil, batchRenameRequest == nil, !selected.isEmpty else { return }
        batchRenameRequest = BatchRenameRequest(items: selected)
    }

    func applyBatchRename(_ plan: BatchRenamePlan) {
        guard !busy, plan.canApply else { return }
        batchRenameRequest = nil
        run("Hromadné přejmenování") { try BatchRename.apply(plan) }
    }
}

struct BatchRenameView: View {
    let model: CommanderModel
    let request: BatchRenameRequest
    @Environment(\.dismiss) private var dismiss
    @State private var input = PreviewInput()
    @State private var preview: Preview?

    private struct PreviewInput: Equatable, Sendable {
        var options = BatchRenameOptions()
        var start = "1"
        var step = "1"
        var digits = "1"

        func parsedOptions() throws -> BatchRenameOptions {
            guard let start = Int(start.trimmingCharacters(in: .whitespaces)),
                  let step = Int(step.trimmingCharacters(in: .whitespaces)),
                  let digits = Int(digits.trimmingCharacters(in: .whitespaces)) else {
                throw CommanderError.message("Začátek, krok a počet číslic čítače musí být celá čísla.")
            }
            var parsed = options
            parsed.counterStart = start
            parsed.counterStep = step
            parsed.counterDigits = digits
            return parsed
        }
    }

    private struct Preview {
        let input: PreviewInput
        let plan: BatchRenamePlan?
        let error: String?
    }

    private var currentPreview: Preview? { preview?.input == input ? preview : nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Hromadné přejmenování").font(.title2.bold())
            HStack(alignment: .top, spacing: 16) {
                GroupBox("Maska") {
                    VStack(alignment: .leading, spacing: 8) {
                        TextField("Název", text: $input.options.nameMask)
                        TextField("Přípona", text: $input.options.extensionMask)
                        Picker("Velikost písmen", selection: $input.options.letterCase) {
                            ForEach(BatchRenameOptions.LetterCase.allCases, id: \.self) { style in
                                Text(caseTitle(style)).tag(style)
                            }
                        }
                    }.padding(4)
                }
                GroupBox("Hledat a nahradit") {
                    VStack(alignment: .leading, spacing: 8) {
                        TextField("Hledat", text: $input.options.find)
                        TextField("Nahradit za", text: $input.options.replacement)
                        HStack(spacing: 12) {
                            Toggle("Regulární výraz", isOn: $input.options.regularExpression)
                            Toggle("Rozlišovat velikost písmen", isOn: $input.options.caseSensitive)
                        }.fixedSize()
                    }.padding(4)
                }
            }
            HStack(alignment: .firstTextBaseline, spacing: 14) {
                Text("Čítač [C]").fontWeight(.medium)
                counterField("Začátek", value: $input.start)
                counterField("Krok", value: $input.step)
                counterField("Číslice", value: $input.digits)
                Spacer()
                Button("Obnovit nastavení") { input = PreviewInput() }
            }
            DisclosureGroup("Značky a příklady") {
                Text("[N] název, [E] přípona, [C] čítač, [P] nadřazená složka. [N1-3] vezme první tři znaky. Například Foto_[C] vytvoří číslované názvy. Regulární výraz lze nahradit zachycenou skupinou, například $1.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 5)
            }
            Table(currentPreview?.plan?.rows ?? []) {
                TableColumn("Současný název") { row in
                    Text(row.source.lastPathComponent).help(row.source.path)
                }.width(min: 125, ideal: 175)
                TableColumn("Nový název") { row in
                    Text(row.proposedName).fontWeight(row.changes ? .medium : .regular)
                }.width(min: 125, ideal: 175)
                TableColumn("Složka") { row in
                    let folder = row.source.deletingLastPathComponent()
                    Text(folder.lastPathComponent.isEmpty ? "/" : folder.lastPathComponent)
                        .help(folder.path)
                }.width(min: 85, ideal: 125)
                TableColumn("Výsledek") { row in
                    if let issue = row.issue {
                        Label(issue, systemImage: "exclamationmark.triangle").foregroundStyle(.red).help(issue)
                    } else {
                        Text(row.changes ? "Přejmenuje se" : "Beze změny").foregroundStyle(.secondary)
                    }
                }.width(min: 150, ideal: 235)
            }
            .accessibilityLabel("Náhled hromadného přejmenování")
            .frame(minHeight: 180)

            HStack {
                if let error = currentPreview?.error {
                    Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
                } else if let rows = currentPreview?.plan?.rows {
                    let conflicts = rows.filter { $0.issue != nil }.count
                    Text("\(rows.filter(\.changes).count) změn z \(rows.count) položek" +
                         (conflicts == 0 ? "" : " · \(conflicts) problémů"))
                } else {
                    ProgressView().controlSize(.small)
                    Text("Připravuji náhled…")
                }
                Spacer()
                Button("Zrušit") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Přejmenovat") {
                    if let plan = currentPreview?.plan { model.applyBatchRename(plan) }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(model.busy || currentPreview?.plan?.canApply != true)
            }
        }
        .padding(18)
        .frame(minWidth: 810, idealWidth: 880, minHeight: 510, idealHeight: 570)
        .task(id: input) { await updatePreview(input) }
    }

    private func counterField(_ label: String, value: Binding<String>) -> some View {
        HStack(spacing: 4) {
            Text(label)
            TextField(label, text: value).labelsHidden().frame(width: 58)
        }
    }

    private func caseTitle(_ style: BatchRenameOptions.LetterCase) -> String {
        switch style {
        case .unchanged: "Ponechat"
        case .lower: "malá"
        case .upper: "VELKÁ"
        case .capitalized: "Velká Na Začátku Slov"
        }
    }

    private func updatePreview(_ input: PreviewInput) async {
        do {
            try await Task.sleep(for: .milliseconds(130))
            let options = try input.parsedOptions()
            let items = request.items
            let worker = Task.detached(priority: .userInitiated) { try BatchRename.preview(items, options: options) }
            let plan = try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
            guard !Task.isCancelled else { return }
            preview = Preview(input: input, plan: plan, error: nil)
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled else { return }
            preview = Preview(input: input, plan: nil, error: error.localizedDescription)
        }
    }
}
