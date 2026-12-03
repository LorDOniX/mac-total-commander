import CommanderCore
import SwiftUI

struct BookmarksEditor: View {
    @Bindable var model: CommanderModel
    @Environment(\.dismiss) private var dismiss
    @State private var selection: String?
    @State private var error: String?
    private var selectedIndex: Int? { selection.flatMap { model.preferences.favoritePaths.firstIndex(of: $0) } }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Záložky").font(.title2.bold())
                Spacer()
                Button("Hotovo") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            List(model.preferences.favoritePaths, id: \.self, selection: $selection) { path in
                VStack(alignment: .leading, spacing: 3) {
                    Text(URL(fileURLWithPath: path).lastPathComponent.isEmpty ? "/" : URL(fileURLWithPath: path).lastPathComponent).fontWeight(.medium)
                    Text(path).font(.system(.caption, design: .monospaced)).foregroundStyle(.secondary)
                }.padding(.vertical, 3).tag(path)
            }.listStyle(.bordered)
                .overlay {
                    if model.preferences.favoritePaths.isEmpty { Text("Přidejte složku tlačítkem dole.").foregroundStyle(.secondary).allowsHitTesting(false) }
                }
            if let error { Text(error).font(.caption).foregroundStyle(.red).lineLimit(3) }
            HStack {
                Button("Přidat složky…") { model.chooseBookmarkFolders() }
                Button("Odebrat") {
                    guard let selection else { return }
                    model.preferences.favoritePaths.removeAll { $0 == selection }
                    self.selection = nil
                }.disabled(selection == nil)
                Button { move(-1) } label: { Image(systemName: "arrow.up") }.help("Posunout výše").disabled((selectedIndex ?? 0) == 0)
                Button { move(1) } label: { Image(systemName: "arrow.down") }.help("Posunout níže").disabled(selectedIndex == nil || selectedIndex == model.preferences.favoritePaths.count - 1)
                Spacer()
                Button("Otevřít") {
                    guard let selection else { return }
                    do {
                        let directory = try DirectoryReader.directory(at: selection, relativeTo: model.tab.directory)
                        model.tab.navigate(directory, showHidden: model.preferences.showHidden)
                        dismiss()
                    } catch { self.error = error.localizedDescription }
                }.disabled(selection == nil)
            }
        }.padding(20).frame(width: 720, height: 430)
    }

    private func move(_ step: Int) {
        guard let index = selectedIndex, model.preferences.favoritePaths.indices.contains(index + step) else { return }
        model.preferences.favoritePaths.swapAt(index, index + step)
    }
}
