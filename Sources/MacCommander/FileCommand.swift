import AppKit
import SwiftUI

enum FileCommand: String, CaseIterable, Identifiable {
    case rename, preview, edit, copy, move, folder, trash, refresh, close, size, merge

    var id: String { rawValue }
    static var standardBar: [Self] { Array(allCases.prefix(8)) }
    private static let keyCodes: [UInt16] = [122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111]

    var defaultKey: Int { Self.allCases.firstIndex(of: self).flatMap { $0 < 9 ? $0 + 2 : nil } ?? 0 }

    static func functionKey(for keyCode: UInt16) -> Int? { keyCodes.firstIndex(of: keyCode).map { $0 + 1 } }

    var title: String {
        switch self {
        case .rename: "Přejmenovat"
        case .preview: "Náhled"
        case .edit: "Upravit"
        case .copy: "Kopírovat"
        case .move: "Přesunout"
        case .folder: "Složka"
        case .trash: "Do Koše"
        case .refresh: "Obnovit"
        case .close: "Zavřít okno"
        case .size: "Velikost"
        case .merge: "Sloučit"
        }
    }

    var icon: String {
        switch self {
        case .rename: "pencil"
        case .preview: "eye"
        case .edit: "square.and.pencil"
        case .copy: "doc.on.doc"
        case .move: "arrow.right.square"
        case .folder: "folder.badge.plus"
        case .trash: "trash"
        case .refresh: "arrow.clockwise"
        case .close: "xmark"
        case .size: "internaldrive"
        case .merge: "square.on.square"
        }
    }

    @MainActor func enabled(in model: CommanderModel) -> Bool {
        switch self {
        case .rename: !model.busy && model.selected.count == 1 && model.tab.remote?.isReadOnly != true
        case .preview: !model.busy && !model.selected.isEmpty
        case .edit, .trash: !model.busy && !model.selected.isEmpty && model.tab.remote?.isReadOnly != true
        case .copy: model.canTransferSelection && !model.selected.isEmpty
        case .move: model.canTransferSelection && !model.selected.isEmpty && model.tab.remote?.isReadOnly != true
        case .folder: !model.busy && model.tab.remote?.isReadOnly != true
        case .refresh, .close: !model.busy
        case .size: !model.busy && model.tab.remote == nil
        case .merge: model.canMergeFolders
        }
    }

    @MainActor func perform(in model: CommanderModel) {
        guard enabled(in: model) else { return }
        switch self {
        case .rename: model.rename()
        case .preview: model.preview()
        case .edit: model.edit()
        case .copy: model.transfer(.copy)
        case .move: model.transfer(.move)
        case .folder: model.newItem(directory: true)
        case .trash: model.trash()
        case .refresh: model.refreshAll()
        case .close: model.closeMainWindow()
        case .size: model.calculateSize()
        case .merge: model.mergeFolders()
        }
    }
}

@MainActor extension Preferences {
    func functionKey(for command: FileCommand) -> Int { functionKeys[command.rawValue] ?? command.defaultKey }

    func keyLabel(for command: FileCommand) -> String? {
        let number = functionKey(for: command)
        return number == 0 ? nil : "F\(number)"
    }

    func menuLabel(_ text: String, for command: FileCommand) -> String {
        keyLabel(for: command).map { text + " · " + $0 } ?? text
    }

    var barCommands: [FileCommand] {
        var seen = Set<FileCommand>()
        return commandBar.compactMap(FileCommand.init(rawValue:)).filter { seen.insert($0).inserted }
    }
}

struct CommandBarEditor: View {
    let preferences: Preferences
    @Environment(\.dismiss) private var dismiss
    @State private var displayed: [FileCommand]
    @State private var keys: [FileCommand: Int]

    init(preferences: Preferences) {
        self.preferences = preferences
        _displayed = State(initialValue: preferences.barCommands)
        _keys = State(initialValue: Dictionary(uniqueKeysWithValues: FileCommand.allCases.map { ($0, preferences.functionKey(for: $0)) }))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Příkazová lišta a klávesy F1–F12").font(.title2.bold())
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(displayed + FileCommand.allCases.filter { !displayed.contains($0) }) { command in
                        row(command)
                        Divider()
                    }
                }
            }
            Text("Zkratky fungují v souborových panelech i pro akce skryté z lišty.")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Button("Výchozí nastavení") {
                    displayed = FileCommand.standardBar
                    keys = Dictionary(uniqueKeysWithValues: FileCommand.allCases.map { ($0, $0.defaultKey) })
                }
                Spacer()
                Button("Zrušit") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Uložit") {
                    preferences.commandBar = displayed.map(\.rawValue)
                    preferences.functionKeys = Dictionary(uniqueKeysWithValues: keys.map { ($0.key.rawValue, $0.value) })
                    dismiss()
                }.keyboardShortcut(.defaultAction)
            }
        }.padding(22).frame(width: 600, height: 525)
    }

    private func row(_ command: FileCommand) -> some View {
        let availableKeys = (1...12).filter { number in
            !keys.contains { $0.key != command && $0.value == number }
        }
        return HStack(spacing: 10) {
            Toggle(isOn: Binding(get: { displayed.contains(command) }, set: { shown in
                if shown { displayed.append(command) }
                else { displayed.removeAll { $0 == command } }
            })) {
                Label(command.title, systemImage: command.icon)
            }
            .accessibilityLabel("Zobrazit na liště · " + command.title)
            Spacer()
            Picker("Zkratka pro \(command.title)", selection: Binding(get: { keys[command] ?? 0 }, set: { number in
                if number == 0 || availableKeys.contains(number) { keys[command] = number }
            })) {
                Text("Bez zkratky").tag(0)
                ForEach(availableKeys, id: \.self) { number in Text("F\(number)").tag(number) }
            }
            .labelsHidden().frame(width: 120)
            .accessibilityLabel("Zkratka pro \(command.title)")
            orderButton(command, step: -1, icon: "chevron.up", label: "Posunout výš")
            orderButton(command, step: 1, icon: "chevron.down", label: "Posunout níž")
        }
        .padding(.vertical, 4)
    }

    private func orderButton(_ command: FileCommand, step: Int, icon: String, label: String) -> some View {
        let index = displayed.firstIndex(of: command)
        return Button {
            if let index, displayed.indices.contains(index + step) { displayed.swapAt(index, index + step) }
        } label: { Image(systemName: icon) }
            .buttonStyle(.borderless)
            .accessibilityLabel(label + " · " + command.title)
            .disabled(index.map { !displayed.indices.contains($0 + step) } ?? true)
    }
}
