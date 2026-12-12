import CommanderCore
import SwiftUI

struct FilePropertiesRequest: Identifiable {
    let id = UUID()
    let file: FileEntry
}

struct FilePropertiesView: View {
    let request: FilePropertiesRequest
    @Environment(\.dismiss) private var dismiss
    @State private var details: [(String, String)] = []
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(request.file.name).font(.title2.bold()).lineLimit(1).truncationMode(.middle)
            if let error {
                Text(error).foregroundStyle(.secondary)
            } else if details.isEmpty {
                ProgressView("Načítám vlastnosti…").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(Array(details.enumerated()), id: \.offset) { _, detail in
                            LabeledContent(detail.0) { Text(detail.1).textSelection(.enabled) }
                            Divider()
                        }
                    }
                }
            }
            Button("Zavřít") { dismiss() }.keyboardShortcut(.cancelAction).frame(maxWidth: .infinity, alignment: .trailing)
        }.padding(22).frame(width: 710, height: 525)
        .task {
            let file = request.file
            let operation = Task.detached(priority: .utility) { try Self.read(file) }
            let result = await withTaskCancellationHandler { await operation.result } onCancel: { operation.cancel() }
            guard !Task.isCancelled else { return }
            switch result {
            case .success(let value): details = value
            case .failure(let failure): error = failure.localizedDescription
            }
        }
    }

    nonisolated private static func read(_ file: FileEntry) throws -> [(String, String)] {
        let url = file.url
        let fm = FileManager.default
        let info = try fm.attributesOfItem(atPath: url.path)
        let values = try? url.resourceValues(forKeys: [.tagNamesKey, .isAliasFileKey, .contentAccessDateKey])
        let attributes = FileMetadata.extendedAttributeNames(url)
        let created = (info[.creationDate] as? Date).map { DisplayFormat.date($0, iso: true) } ?? "—"
        let accessed = values?.contentAccessDate.map { DisplayFormat.date($0, iso: true) } ?? "—"
        let modified = (info[.modificationDate] as? Date).map { DisplayFormat.date($0, iso: true) } ?? "—"
        let mode = (info[.posixPermissions] as? NSNumber).map { String(format: "%04o", $0.intValue) } ?? "—"
        let type = file.isSymbolicLink ? "Symbolický odkaz" :
            (values?.isAliasFile == true ? "Alias Finderu" : (file.isDirectory ? "Složka" : "Soubor"))
        var result = [
            ("Cesta", url.path), ("Typ", type), ("Velikost", file.isDirectory ? "Spočítat přes View → Calculate size…" :
                DisplayFormat.size(file.size, exact: true)), ("Vytvořeno", created), ("Změněno", modified), ("Přístup", accessed),
            ("Vlastník", file.owner ?? "—"), ("Skupina", file.group ?? "—"), ("Oprávnění POSIX", mode),
            ("Tagy Finderu", values?.tagNames?.joined(separator: ", ").nonEmpty ?? "—"),
            ("Rozšířené atributy", attributes.isEmpty ? "—" : attributes.joined(separator: "\n"))
        ]
        if file.isSymbolicLink {
            result.insert(("Cíl odkazu", (try? fm.destinationOfSymbolicLink(atPath: url.path)) ?? "—"), at: 2)
        }
        return result
    }
}

private extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}
