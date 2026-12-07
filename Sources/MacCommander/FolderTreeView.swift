import CommanderCore
import SwiftUI

@MainActor @Observable
private final class FolderTreeNode: Identifiable {
    let url: URL
    var children: [FolderTreeNode]?
    var expanded = false
    var loading = false
    var error: String?

    init(_ url: URL) { self.url = url }
}

struct FolderTreeView: View {
    let tab: FolderTab
    let showHidden: Bool
    let navigate: (URL) -> Void
    @State private var root: FolderTreeNode

    init(tab: FolderTab, showHidden: Bool, navigate: @escaping (URL) -> Void) {
        self.tab = tab
        self.showHidden = showHidden
        self.navigate = navigate
        _root = State(initialValue: FolderTreeNode(tab.directory))
    }

    private struct Row: Identifiable {
        let node: FolderTreeNode
        let depth: Int
        var id: URL { node.url }
    }

    private var rows: [Row] {
        var result: [Row] = []
        func append(_ node: FolderTreeNode, depth: Int) {
            result.append(Row(node: node, depth: depth))
            if node.expanded, let children = node.children {
                for child in children { append(child, depth: depth + 1) }
            }
        }
        append(root, depth: 0)
        return result
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Text("Strom složek").fontWeight(.semibold)
                Spacer()
                Button { navigate(parent(of: root.url)) } label: { Image(systemName: "arrow.up") }
                    .help("Přejít nad kořen stromu").accessibilityLabel("Přejít nad kořen stromu")
                    .disabled(root.url.path == "/")
                Button { reset(at: root.url) } label: { Image(systemName: "arrow.clockwise") }
                    .help("Obnovit strom").accessibilityLabel("Obnovit strom")
            }
            .padding(.horizontal, 7).frame(height: 25).background(CommanderStyle.chrome)
            Divider()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 1) {
                    ForEach(rows) { row in treeRow(row) }
                }.padding(3)
            }
        }
        .font(.system(size: 12)).buttonStyle(.plain)
        .background(.white)
        .onAppear { reveal(tab.directory, in: root) }
        .onChange(of: tab.directory) { _, directory in
            if contains(directory, in: root.url) { reveal(directory, in: root) }
            else { reset(at: directory) }
        }
        .onChange(of: showHidden) { _, _ in reset(at: root.url) }
    }

    private func treeRow(_ row: Row) -> some View {
        let node = row.node
        let name = node.url.lastPathComponent.isEmpty ? "/" : node.url.lastPathComponent
        let selected = node.url.path == tab.directory.path
        return HStack(spacing: 4) {
            if node.loading {
                ProgressView().controlSize(.mini).frame(width: 14, height: 14)
            } else if node.children?.isEmpty == true {
                Color.clear.frame(width: 14, height: 14)
            } else {
                Button {
                    if node.expanded && node.error == nil { node.expanded = false }
                    else { expand(node) }
                } label: {
                    Image(systemName: node.error != nil ? "exclamationmark.triangle" : node.expanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 9, weight: .semibold)).frame(width: 14, height: 19)
                }
                .help(node.error ?? (node.expanded ? "Sbalit" : "Rozbalit"))
                .accessibilityLabel(node.error == nil ? (node.expanded ? "Sbalit \(name)" : "Rozbalit \(name)") : "Znovu načíst \(name)")
            }
            Button { navigate(node.url) } label: {
                Label(name, systemImage: node.expanded ? "folder" : "folder.fill")
                    .lineLimit(1).truncationMode(.middle)
                    .frame(maxWidth: .infinity, minHeight: 20, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .help(node.url.path)
            .accessibilityAddTraits(selected ? .isSelected : [])
        }
        .padding(.leading, CGFloat(min(row.depth, 12)) * 10 + 3)
        .padding(.trailing, 3)
        .background(selected ? Color.accentColor.opacity(0.18) : .clear, in: RoundedRectangle(cornerRadius: 4))
    }

    private func parent(of url: URL) -> URL {
        if let remote = tab.remote { return remote.url(RemotePath.parent(url.path)) }
        return url.deletingLastPathComponent()
    }

    private func contains(_ directory: URL, in ancestor: URL) -> Bool {
        guard directory.scheme == ancestor.scheme, directory.host == ancestor.host else { return false }
        return directory.path == ancestor.path || directory.path.hasPrefix(ancestor.path == "/" ? "/" : ancestor.path + "/")
    }

    private func reset(at directory: URL) {
        root = FolderTreeNode(directory)
        reveal(tab.directory, in: root)
    }

    private func reveal(_ directory: URL, in node: FolderTreeNode) {
        if node === root || directory.path != node.url.path { expand(node) }
        else { return }
        if let child = node.children?.first(where: { contains(directory, in: $0.url) }) {
            reveal(directory, in: child)
        }
    }

    private func expand(_ node: FolderTreeNode) {
        node.expanded = true
        guard node.children == nil, !node.loading else { return }
        node.loading = true
        node.error = nil
        let url = node.url
        let remote = tab.remote
        let hidden = showHidden
        Task { [weak node] in
            let result = await Task.detached(priority: .utility) {
                let folders: [URL]
                if let remote {
                    folders = try remote.list(url.path).filter {
                        $0.kind == .directory && (hidden || !$0.name.hasPrefix("."))
                    }.map { remote.url(try RemotePath.child(url.path, $0.name)) }
                } else {
                    folders = try DirectoryReader.readFolders(url, showHidden: hidden)
                }
                return folders.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
            }.result
            guard let node else { return }
            node.loading = false
            switch result {
            case .success(let folders):
                node.children = folders.map(FolderTreeNode.init)
                if node.expanded, let child = node.children?.first(where: { contains(tab.directory, in: $0.url) }) {
                    reveal(tab.directory, in: child)
                }
            case .failure(let error):
                node.error = error.localizedDescription
            }
        }
    }
}
