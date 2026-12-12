import AppKit
import CommanderCore
import SwiftUI

enum SourceManager: String, Identifiable {
    case smb, bonjour, android, cloud, provider
    var id: String { rawValue }
}

@MainActor extension CommanderModel {
    func attachSource(_ session: RemoteSession, to target: FolderTab) async throws {
        let items = try await Task.detached(priority: .userInitiated) { try session.list("/") }.value
        guard !busy else { throw CommanderError.message("Počkejte na dokončení probíhající operace.") }
        target.connect(session, path: "/", items: items, showHidden: preferences.showHidden)
        focusRequest += 1
        message = "Připojeno: \(session.profile.name)"
    }

    func chooseExecutable(title: String) -> URL? {
        let panel = NSOpenPanel()
        panel.title = title
        panel.canChooseDirectories = false
        panel.resolvesAliases = true
        return panel.runModal() == .OK ? panel.url : nil
    }
}

struct AndroidDevicesView: View {
    let model: CommanderModel
    let target: FolderTab
    @Environment(\.dismiss) private var dismiss
    @AppStorage("androidADBPath") private var adbPath = ""
    @State private var devices: [AndroidDevice] = []
    @State private var message: String?
    @State private var working = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Zařízení Android").font(.title2.bold())
            Text("Zobrazí autorizovaná zařízení připojená k Android SDK Platform Tools a jejich sdílené úložiště.")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Text(adbPath.isEmpty ? "Cesta k adb" : adbPath).lineLimit(1).truncationMode(.middle)
                Spacer()
                Button("Vybrat adb…") {
                    if let url = model.chooseExecutable(title: "Vyberte adb z Android SDK Platform Tools") {
                        adbPath = url.path
                        Task { await scan() }
                    }
                }
                Button("Obnovit zařízení") { Task { await scan() } }.disabled(adbPath.isEmpty)
            }.disabled(working)
            List(devices) { device in
                HStack {
                    VStack(alignment: .leading) {
                        Text(device.name)
                        Text("\(device.id) · \(device.authorized ? "Připraveno" : device.state)")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Otevřít") {
                        Task { await open(device) }
                    }.disabled(!device.authorized || working || model.busy)
                }.buttonStyle(.borderless)
            }
            if let message { Text(message).font(.caption).textSelection(.enabled) }
            HStack {
                if working { ProgressView().controlSize(.small) }
                Spacer()
                Button("Zavřít") { dismiss() }.keyboardShortcut(.cancelAction).disabled(working)
            }
        }.padding(22).frame(width: 615, height: 395)
            .interactiveDismissDisabled(working)
            .task {
                if adbPath.isEmpty {
                    let candidates = [FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Android/sdk/platform-tools/adb").path,
                                      "/opt/homebrew/bin/adb", "/usr/local/bin/adb"]
                    adbPath = candidates.first(where: FileManager.default.isExecutableFile(atPath:)) ?? ""
                }
                if !adbPath.isEmpty { await scan() }
            }
    }

    private func scan() async {
        guard !working else { return }
        working = true
        defer { working = false }
        let exe = URL(fileURLWithPath: adbPath)
        let result = await Task.detached(priority: .userInitiated) { Result { try AndroidDevice.connected(using: exe) } }.value
        switch result {
        case .success(let value):
            devices = value
            message = value.isEmpty ? "ADB nenašlo žádné zařízení." : nil
        case .failure(let error):
            devices = []
            message = error.localizedDescription
        }
    }

    private func open(_ device: AndroidDevice) async {
        guard device.authorized, !working else { return }
        working = true
        defer { working = false }
        do {
            try await model.attachSource(RemoteSession(android: device, adb: URL(fileURLWithPath: adbPath)), to: target)
            dismiss()
        } catch { message = error.localizedDescription }
    }
}

struct ProviderConnectView: View {
    let model: CommanderModel
    let target: FolderTab
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var executable: URL?
    @State private var error: String?
    @State private var working = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Externí poskytovatel").font(.title2.bold())
            Text("Připojí program s rozhraním poskytovatele v1 pro výpis a stahování. Program se spustí s právy tvého účtu.")
                .font(.caption).foregroundStyle(.secondary)
            TextField("Název zdroje", text: $name)
            HStack {
                Text(executable?.path ?? "Spustitelný soubor").lineLimit(1).truncationMode(.middle)
                Spacer()
                Button("Vybrat program…") { executable = model.chooseExecutable(title: "Vyberte program poskytovatele") }
            }.disabled(working)
            if let error { Text(error).foregroundStyle(.red).textSelection(.enabled) }
            HStack {
                if working { ProgressView().controlSize(.small) }
                Spacer()
                Button("Zavřít") { dismiss() }.keyboardShortcut(.cancelAction).disabled(working)
                Button("Spustit a připojit") { Task { await connect() } }.disabled(executable == nil || working || model.busy)
            }
        }.padding(22).frame(width: 595).interactiveDismissDisabled(working)
    }

    private func connect() async {
        guard let executable, !working else { return }
        working = true
        defer { working = false }
        do {
            let provider = try ExternalFileProvider(name: name, executable: executable)
            try await model.attachSource(RemoteSession(provider: provider), to: target)
            dismiss()
        } catch { self.error = error.localizedDescription }
    }
}
