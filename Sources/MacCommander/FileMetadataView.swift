import CommanderCore
import SwiftUI

struct FileMetadataRequest: Identifiable {
    enum Kind { case dates, permissions }
    let id = UUID()
    let files: [URL]
    let kind: Kind
}

struct FileMetadataView: View {
    let model: CommanderModel
    let request: FileMetadataRequest
    @Environment(\.dismiss) private var dismiss
    @State private var items: [FileMetadata.Item] = []
    @State private var error: String?
    @State private var mode = ""
    @State private var creation = false
    @State private var modification = true
    @State private var access = false
    @State private var newCreation = Date()
    @State private var newModification = Date()
    @State private var newAccess = Date()

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(request.kind == .permissions ? "Změnit oprávnění" : "Změnit data").font(.title2.bold())
            if request.kind == .permissions {
                TextField("Oprávnění (tři osmičkové číslice)", text: $mode)
            } else {
                dateRow("Vytvořeno", enabled: $creation, date: $newCreation)
                dateRow("Změněno", enabled: $modification, date: $newModification)
                dateRow("Přístup", enabled: $access, date: $newAccess)
                Text(TimeZone.current.localizedName(for: .generic, locale: .current) ?? TimeZone.current.identifier)
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let error {
                Text(error).foregroundStyle(.red)
            } else if items.isEmpty {
                ProgressView("Načítám údaje…")
            }
            List(items) { item in
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.url.lastPathComponent).help(item.url.path)
                    if request.kind == .permissions {
                        Text(String(format: "%03o", item.mode) + (value.map { " → " + String(format: "%03o", $0) } ?? ""))
                    } else {
                        if let old = item.dates.creation, creation { datePreview("Vytvořeno", old: old, new: newCreation) }
                        if let old = item.dates.modification, modification { datePreview("Změněno", old: old, new: newModification) }
                        if let old = item.dates.access, access { datePreview("Přístup", old: old, new: newAccess) }
                    }
                }.font(.callout)
            }
            HStack {
                Spacer()
                Button("Zrušit") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Použít na \(items.count) položek") {
                    guard let change else { return }
                    let items = items
                    dismiss()
                    model.run(request.kind == .permissions ? "Změna oprávnění" : "Změna data") {
                        FileMetadata.apply(change, to: items)
                    }
                }.keyboardShortcut(.defaultAction).disabled(items.isEmpty || change == nil || model.busy)
            }
        }
        .padding(22).frame(width: 720, height: 525)
        .task {
            let paths = request.files
            let result = await Task.detached(priority: .utility) { Result { try paths.map(FileMetadata.Item.init) } }.value
            guard !Task.isCancelled else { return }
            switch result {
            case .success(let value):
                items = value
                if let first = value.first {
                    if value.allSatisfy({ $0.mode == first.mode }) { mode = String(format: "%03o", first.mode) }
                    if let date = first.dates.creation { newCreation = date }
                    if let date = first.dates.modification { newModification = date }
                    if let date = first.dates.access { newAccess = date }
                }
            case .failure(let failure): error = failure.localizedDescription
            }
        }
    }

    private var value: UInt16? {
        guard mode.utf8.count == 3, mode.utf8.allSatisfy({ (48...55).contains($0) }) else { return nil }
        return UInt16(mode, radix: 8)
    }
    private var change: FileMetadata.Change? {
        if request.kind == .permissions { return value.map(FileMetadata.Change.permissions) }
        let dates = FileMetadata.Dates(creation: creation ? newCreation : nil, modification: modification ? newModification : nil,
                                       access: access ? newAccess : nil)
        return dates.isEmpty ? nil : .dates(dates)
    }

    private func dateRow(_ title: String, enabled: Binding<Bool>, date: Binding<Date>) -> some View {
        HStack {
            Toggle(title, isOn: enabled).frame(width: 145, alignment: .leading)
            DatePicker(title, selection: date, displayedComponents: [.date, .hourAndMinute])
                .labelsHidden().disabled(!enabled.wrappedValue)
        }
    }
    private func datePreview(_ title: String, old: Date, new: Date) -> some View {
        Text("\(title) · \(DisplayFormat.date(old, iso: true)) → \(DisplayFormat.date(new, iso: true))")
            .font(.caption).foregroundStyle(.secondary)
    }
}

@MainActor extension CommanderModel {
    var canChangeFileMetadata: Bool {
        !busy && tab.remote == nil && !selected.isEmpty && selected.allSatisfy { !$0.isSymbolicLink }
    }

    func changeMetadata(_ kind: FileMetadataRequest.Kind) {
        guard canChangeFileMetadata else { return }
        fileMetadataRequest = FileMetadataRequest(files: selected.map(\.url), kind: kind)
    }
}
