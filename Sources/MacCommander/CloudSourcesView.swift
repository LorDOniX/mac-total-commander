import CommanderCore
import SwiftUI

struct CloudSourcesView: View {
    let model: CommanderModel
    let target: FolderTab
    @Environment(\.dismiss) private var dismiss
    @State private var roots: [URL]?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Cloudová úložiště").font(.title2.bold())
            if let roots {
                List(roots, id: \.self) { url in
                    HStack {
                        VStack(alignment: .leading) {
                            Label(CloudFiles.name(url), systemImage: "cloud")
                            Text(url.path).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer()
                        Button("Otevřít") {
                            target.navigate(url, showHidden: model.preferences.showHidden)
                            model.focusRequest += 1
                            dismiss()
                        }
                    }
                }.overlay {
                    if roots.isEmpty { Text("macOS nezobrazuje žádná připojená cloudová úložiště.").foregroundStyle(.secondary) }
                }
            } else { ProgressView("Načítám úložiště…").frame(maxWidth: .infinity, maxHeight: .infinity) }
            Button("Zavřít") { dismiss() }.keyboardShortcut(.cancelAction).frame(maxWidth: .infinity, alignment: .trailing)
        }.padding(22).frame(width: 665, height: 350)
            .task { roots = await Task.detached(priority: .utility) { CloudFiles.locations() }.value }
    }
}

@MainActor extension CommanderModel {
    var canDownloadCloudFiles: Bool {
        !busy && tab.remote == nil && selected.contains { $0.availability == .online && !$0.isDirectory && !$0.isSymbolicLink }
    }

    func downloadCloudFiles() {
        guard canDownloadCloudFiles else { return }
        let files = selected.filter { $0.availability == .online && !$0.isDirectory && !$0.isSymbolicLink }.map(\.url)
        run("Požadavek na stažení cloudových souborů") { CloudFiles.materialize(files) }
    }
}
