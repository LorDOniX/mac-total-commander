import AppKit
import CommanderCore
import SwiftUI

struct SMBConnectionsView: View {
    let model: CommanderModel
    let target: FolderTab
    @Environment(\.dismiss) private var dismiss
    @AppStorage("recentSMBShares") private var recentData = Data()
    @State private var address: String
    @State private var mounts: [URL] = []
    @State private var working = false
    @State private var error: String?

    init(model: CommanderModel, target: FolderTab, initialAddress: String = "") {
        self.model = model
        self.target = target
        _address = State(initialValue: initialAddress)
    }

    private var recent: [String] { (try? JSONDecoder().decode([String].self, from: recentData)) ?? [] }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Sdílení SMB").font(.title2.bold())
            HStack {
                TextField("Adresa sdílení", text: $address, prompt: Text("smb://server/sdileni")).onSubmit(connect)
                Menu("Poslední adresy") {
                    ForEach(recent, id: \.self) { value in Button(value) { address = value } }
                }.fixedSize().disabled(recent.isEmpty)
            }.disabled(working)
            Text("Přihlášení spravuje macOS. Otevřené sdílení lze použít v souborovém panelu.")
                .font(.caption).foregroundStyle(.secondary)
            List(mounts, id: \.self) { mount in
                HStack {
                    Label(mount.lastPathComponent, systemImage: "externaldrive.connected.to.line.below").help(mount.path)
                    Spacer()
                    Button("Otevřít") { open(mount) }
                    Button("Odpojit") { unmount(mount) }
                }.buttonStyle(.borderless).disabled(working || model.busy)
            }.overlay {
                if mounts.isEmpty { Text("Žádné připojené SMB svazky.").foregroundStyle(.secondary) }
            }
            if let error { Text(error).foregroundStyle(.red).textSelection(.enabled) }
            HStack {
                if working { ProgressView().controlSize(.small) }
                Spacer()
                Button("Zavřít") { dismiss() }.keyboardShortcut(.cancelAction).disabled(working)
                Button("Připojit a otevřít", action: connect)
                    .keyboardShortcut(.defaultAction).disabled(address.isEmpty || working || model.busy)
            }
        }.padding(22).frame(width: 615, height: 395)
            .interactiveDismissDisabled(working)
            .task { await reload() }
    }

    private func reload() async { mounts = await Task.detached { SMBShare.mounted() }.value }

    private func connect() {
        guard !working, !model.busy else { return }
        let url: URL
        do { url = try SMBShare.address(address) }
        catch { self.error = error.localizedDescription; return }
        working = true
        error = nil
        Task {
            let result = await Task.detached(priority: .userInitiated) { Result { try SMBShare.mount(url) } }.value
            working = false
            switch result {
            case .success(let mount):
                let address = url.absoluteString
                if let data = try? JSONEncoder().encode(Array(([address] + recent.filter { $0 != address }).prefix(15))) { recentData = data }
                open(mount)
            case .failure(let failure): error = failure.localizedDescription
            }
        }
    }

    private func open(_ url: URL) {
        target.navigate(url, showHidden: model.preferences.showHidden)
        model.focusRequest += 1
        dismiss()
    }

    private func unmount(_ url: URL) {
        guard !working, !model.busy else { return }
        working = true
        error = nil
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                Result {
                    guard SMBShare.isMountedShare(url) else { throw CommanderError.message("Vybraný SMB svazek už není připojen.") }
                    try NSWorkspace.shared.unmountAndEjectDevice(at: url)
                }
            }.value
            if case .failure(let failure) = result { error = failure.localizedDescription }
            await reload()
            working = false
        }
    }
}
