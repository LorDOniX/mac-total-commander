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
    @State private var source: ArchiveFileSource?
    @State private var directory: URL?
    @State private var selected: URL?
    @State private var password = ""
    @State private var revision = 0
    @State private var loading = true
    @State private var error: String?

    private var activeDirectory: URL? { directory ?? source?.root }
    private var path: String { activeDirectory?.path ?? "/" }
    private var children: [FileEntry] {
        guard let source, let activeDirectory else { return [] }
        return (try? source.entries(in: activeDirectory, showHidden: true)) ?? []
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(request.source.lastPathComponent, systemImage: "shippingbox").font(.title2.bold())
            HStack {
                Button("O úroveň výše", systemImage: "arrow.up") {
                    directory = activeDirectory?.deletingLastPathComponent()
                    selected = nil
                }.disabled(path == "/")
                Text(path).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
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
                        Label(item.name, systemImage: item.isDirectory ? "folder" : "doc")
                        Spacer()
                        if !item.isDirectory { Text(DisplayFormat.size(item.size, exact: model.preferences.exactSizes)) }
                    }
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) { if item.isDirectory { directory = item.url; selected = nil } }
                    .tag(item.id)
                }
            }
            HStack {
                if let item = children.first(where: { $0.id == selected }) {
                    if !item.isDirectory {
                        Button("Rozbalit do druhého panelu") { export(item) }
                            .disabled(request.destination == nil || model.busy)
                    } else {
                        Button("Otevřít složku") { directory = item.url; selected = nil }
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
            let task = Task.detached(priority: .utility) {
                try ArchiveFileSource(members: FileOperations.archiveMembers(source, password: key))
            }
            let result = await withTaskCancellationHandler { await task.result } onCancel: { task.cancel() }
            guard !Task.isCancelled else { return }
            loading = false
            switch result {
            case .success(let value): self.source = value
            case .failure(let failure): error = failure.localizedDescription
            }
        }
    }

    private func reload() {
        loading = true
        source = nil
        directory = nil
        error = nil
        selected = nil
        revision += 1
    }

    private func export(_ member: FileEntry) {
        guard let destination = request.destination else { return }
        let key = password.isEmpty ? nil : password
        let source = request.source
        let limit = model.preferences.archiveLimitBytes
        let target = destination.appendingPathComponent(member.name)
        dismiss()
        model.run("Rozbalení položky") {
            try FileOperations.extractArchiveMember(String(member.url.path.dropFirst()), from: source, to: target, password: key, maximumBytes: limit)
            var report = OperationReport()
            report.completed = [target]
            return report
        }
    }
}
