import CommanderCore
import SwiftUI

struct ArchiveRequest: Identifiable {
    let id = UUID()
    let source: URL
    let destination: URL?
}

struct ArchiveBrowserView: View {
    let model: CommanderModel
    let request: ArchiveRequest
    @Environment(\.dismiss) private var dismiss
    @State private var members: [ArchiveMember] = []
    @State private var path = ""
    @State private var selected: String?
    @State private var password = ""
    @State private var revision = 0
    @State private var loading = true
    @State private var error: String?

    private struct Item: Identifiable {
        let id: String
        let name: String
        let member: ArchiveMember?
    }

    private var children: [Item] {
        let prefix = path.isEmpty ? "" : path + "/"
        var children: [String: Item] = [:]
        for member in members where member.path.hasPrefix(prefix) && member.path != path {
            let beyond = member.path.dropFirst(prefix.count)
            let name = String(beyond.prefix { $0 != "/" })
            let id = prefix + name
            let file = member.isDirectory || beyond.contains("/") ? nil : member
            // A virtual directory wins over an ambiguous entry of the same name.
            if children[id] == nil || file == nil { children[id] = Item(id: id, name: name, member: file) }
        }
        return children.values.sorted {
            if ($0.member == nil) != ($1.member == nil) { return $0.member == nil }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(request.source.lastPathComponent, systemImage: "shippingbox").font(.title2.bold())
            HStack {
                Button("O úroveň výše", systemImage: "arrow.up") {
                    path = path.split(separator: "/").dropLast().joined(separator: "/")
                    selected = nil
                }.disabled(path.isEmpty)
                Text("/" + path).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                Spacer()
                SecureField("Heslo archivu", text: $password).frame(width: 170).onSubmit(reload)
                Button("Načíst", action: reload)
            }
            if loading {
                ProgressView("Načítám obsah archivu…").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let error {
                Text(error).frame(maxWidth: .infinity, maxHeight: .infinity).textSelection(.enabled)
            } else {
                List(children, selection: $selected) { item in
                    HStack {
                        Label(item.name, systemImage: item.member == nil ? "folder" : "doc")
                        Spacer()
                        if let size = item.member?.size { Text(DisplayFormat.size(size, exact: model.preferences.exactSizes)) }
                    }
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) { if item.member == nil { path = item.id; selected = nil } }
                    .tag(item.id)
                }
            }
            HStack {
                if let item = children.first(where: { $0.id == selected }) {
                    if let member = item.member {
                        Button("Rozbalit do druhého panelu") { export(member, name: item.name) }
                            .disabled(request.destination == nil || model.busy)
                    } else {
                        Button("Otevřít složku") { path = item.id; selected = nil }
                    }
                }
                Spacer()
                Button("Zavřít") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(22).frame(width: 740, height: 490)
        .task(id: revision) {
            let key = password.isEmpty ? nil : password
            let source = request.source
            let task = Task.detached(priority: .utility) { try FileOperations.archiveMembers(source, password: key) }
            let result = await withTaskCancellationHandler { await task.result } onCancel: { task.cancel() }
            guard !Task.isCancelled else { return }
            loading = false
            switch result {
            case .success(let value): members = value
            case .failure(let failure): error = failure.localizedDescription
            }
        }
    }

    private func reload() {
        loading = true
        path = ""
        error = nil
        selected = nil
        revision += 1
    }

    private func export(_ member: ArchiveMember, name: String) {
        guard let destination = request.destination else { return }
        let key = password.isEmpty ? nil : password
        let source = request.source
        let limit = model.preferences.archiveLimitBytes
        let target = destination.appendingPathComponent(name)
        dismiss()
        model.run("Rozbalení položky") {
            try FileOperations.extractArchiveMember(member.path, from: source, to: target, password: key, maximumBytes: limit)
            var report = OperationReport()
            report.completed = [target]
            return report
        }
    }
}
