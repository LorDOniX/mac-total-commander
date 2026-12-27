import AppKit
import CommanderCore
import Security
import SwiftUI

enum ServerProfiles {
    private static let key = "remoteServerProfiles"
    private static let service = "cz.makudera.maccommander.server-password"

    static func load() -> [ServerProfile] {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode([ServerProfile].self, from: $0) } ?? []
    }

    static func save(_ profiles: [ServerProfile]) throws {
        UserDefaults.standard.set(try JSONEncoder().encode(profiles), forKey: key)
    }

    static func password(for id: UUID) throws -> String {
        var query = keychainQuery(id)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return "" }
        try check(status)
        guard let data = item as? Data, let password = String(data: data, encoding: .utf8) else {
            throw CommanderError.message("Heslo v Klíčence nelze načíst.")
        }
        return password
    }

    static func setPassword(_ password: String, for id: UUID) throws {
        var query = keychainQuery(id)
        if password.isEmpty {
            let status = SecItemDelete(query as CFDictionary)
            if status != errSecItemNotFound { try check(status) }
            return
        }
        let value = Data(password.utf8)
        let attributes = [kSecValueData as String: value] as CFDictionary
        let status = SecItemUpdate(query as CFDictionary, attributes)
        if status == errSecItemNotFound {
            query[kSecValueData as String] = value
            try check(SecItemAdd(query as CFDictionary, nil))
        } else { try check(status) }
    }

    private static func keychainQuery(_ id: UUID) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: id.uuidString]
    }

    private static func check(_ status: OSStatus) throws {
        guard status == errSecSuccess else {
            throw CommanderError.message((SecCopyErrorMessageString(status, nil) as String?) ?? "Klíčenka vrátila chybu \(status).")
        }
    }
}

extension CommanderModel {
    var canTransferSelection: Bool {
        guard other.current.remote?.isReadOnly != true else { return false }
        if tab.remote?.archiveURL != nil && other.current.remote != nil { return false }
        return tab.remote != nil || other.current.remote != nil ? !busy : canAddTransfer
    }

    var connectedTabs: [FolderTab] { (left.tabs + right.tabs).filter { $0.remote != nil } }
    func isConnected(_ session: RemoteSession) -> Bool {
        connectedTabs.contains { $0.remote?.profile == session.profile }
    }

    func storeServer(_ profile: ServerProfile, password: String?) throws {
        var profiles = ServerProfiles.load()
        if let index = profiles.firstIndex(where: { $0.id == profile.id }) { profiles[index] = profile }
        else { profiles.append(profile) }
        if let password { try ServerProfiles.setPassword(password, for: profile.id) }
        try ServerProfiles.save(profiles)
        serverProfiles = profiles
    }

    func disconnect(_ folder: FolderTab) {
        guard !busy else { return }
        folder.disconnect(showHidden: preferences.showHidden)
        message = "Server odpojený."
    }

    func transferRemote(_ kind: TransferKind) {
        guard canTransferSelection, !selected.isEmpty,
              kind != .move || tab.remote?.isReadOnly != true else { return }
        let sources = selected.map { tab.fileLocation($0.url) }
        let destination = other.current
        let name = kind == .copy ? "Kopírování" : "Přesun"
        let alert = NSAlert()
        alert.messageText = name
        alert.informativeText = "Položky: \(sources.count)\nCíl: \(destination.location.display)"
        alert.addButton(withTitle: kind == .copy ? "Kopírovat" : "Přesunout")
        alert.addButton(withTitle: "Zrušit")
        let controls = NSView(frame: NSRect(x: 0, y: 0, width: 410, height: 64))
        let path = NSTextField(string: destination.directory.path)
        path.toolTip = "Cílová složka ve druhém panelu"
        path.setAccessibilityLabel("Cílová složka")
        path.frame = NSRect(x: 0, y: 35, width: 410, height: 24)
        let collision = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 410, height: 27))
        collision.addItems(withTitles: ["Přeskočit existující", "Ponechat obě položky"])
        controls.addSubview(path); controls.addSubview(collision)
        alert.accessoryView = controls
        alert.window.initialFirstResponder = path
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        do {
            let target = destination.fileLocation(try destination.resolveDirectory(path.stringValue))
            let policy: TransferCollision = collision.indexOfSelectedItem == 0 ? .skip : .keepBoth
            tab.saveSelection()
            run(name) { try RemoteFiles.transfer(sources, to: target, kind: kind, collision: policy) }
        } catch { alertMessage = error.localizedDescription }
    }

    enum RemoteOpenAction { case preview, open, edit }

    func fetchRemoteFile(_ session: RemoteSession, path: String, action: RemoteOpenAction) {
        guard !busy else { return }
        if action == .edit, let existing = remoteEdits.first(where: { $0.session.profile == session.profile && $0.remotePath == path }) {
            openRemoteEditor(existing)
            showRemoteEdits = true
            return
        }
        busy = true
        let archive = session.archiveURL != nil
        message = archive ? "Rozbaluji soubor…" : "Stahuji soubor ze serveru…"
        Task {
            let result = await Task.detached(priority: .userInitiated) { Result { try RemoteFiles.checkout(session, path: path) } }.value
            busy = false
            switch result {
            case .success(let edit):
                switch action {
                case .preview: previewURL = edit.localURL
                case .open: NSWorkspace.shared.open(edit.localURL)
                case .edit: remoteEdits.append(edit); openRemoteEditor(edit); showRemoteEdits = true
                }
                message = archive ? "Soubor rozbalený." : "Soubor stažený."
            case .failure(let error):
                message = archive ? "Rozbalení selhalo." : "Stažení selhalo."
                alertMessage = error.localizedDescription
            }
            runNextTransfer()
        }
    }

    func openRemoteEditor(_ edit: RemoteFiles.Edit) {
        let editor = URL(fileURLWithPath: preferences.editorPath)
        NSWorkspace.shared.open([edit.localURL], withApplicationAt: editor, configuration: .init()) { _, error in
            if let error { Task { @MainActor in self.alertMessage = error.localizedDescription } }
        }
    }

    func uploadRemoteEdit(_ edit: RemoteFiles.Edit) async throws {
        guard !busy, isConnected(edit.session),
              let index = remoteEdits.firstIndex(where: { $0.localURL == edit.localURL }) else { return }
        busy = true
        defer { busy = false; runNextTransfer() }
        message = "Nahrávám změny na server…"
        do {
            let saved = try await Task.detached(priority: .userInitiated) { try RemoteFiles.save(edit) }.value
            remoteEdits[index] = saved
            message = saved.digest == edit.digest ? "Pracovní kopie se nezměnila." : "Změny uloženy na server."
            refreshAll()
        } catch {
            message = "Uložení na server selhalo."
            throw error
        }
    }
}

struct ServerConnectionsView: View {
    @Bindable var model: CommanderModel
    let target: FolderTab
    var suggestedProfile: ServerProfile? = nil
    @Environment(\.dismiss) private var dismiss
    @State private var draft = ServerProfile()
    @State private var password = ""
    @State private var port = "22"
    @State private var selection: UUID?
    @State private var working = false
    @State private var error: String?
    @State private var hostTrust: HostTrust?
    @State private var forgetPassword = false
    @State private var rememberConnection = true

    private struct HostTrust: Identifiable {
        var id: UUID { profile.id }
        var profile: ServerProfile
        let password: String
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Připojení k serveru").font(.title2.bold())
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Uložené servery").font(.headline)
                    List(selection: $selection) {
                        ForEach(model.serverProfiles) { profile in
                            Text(profile.name.isEmpty ? profile.host : profile.name)
                                .tag(profile.id)
                        }
                    }.frame(width: 205, height: 245)
                    Button("Nový server") { selection = nil; load(nil) }
                }
                Form {
                    TextField("Název profilu", text: $draft.name)
                    Picker("Protokol", selection: $draft.transport) {
                        ForEach(RemoteProtocol.serverProtocols, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    TextField("Server", text: $draft.host,
                              prompt: Text(draft.transport.isWebDAV ? "Server nebo URL WebDAV" : "Adresa serveru"))
                    TextField("Port", text: $port)
                    TextField("Uživatel", text: $draft.username)
                    SecureField("Heslo", text: $password, prompt: Text(selection == nil ? "" : "Použít heslo z Klíčenky"))
                    TextField("Počáteční složka", text: $draft.initialDirectory)
                    if draft.transport.isWebDAV {
                        TextField("Cesta služby WebDAV", text: Binding(get: { draft.webDAVBasePath ?? "/" },
                                                                       set: { draft.webDAVBasePath = $0 }))
                    }
                    if selection != nil { Toggle("Odstranit uložené heslo", isOn: $forgetPassword) }
                    if draft.transport == .sftp, let key = draft.hostKey {
                        HStack {
                            Text(key.fingerprint).font(.caption).lineLimit(1).truncationMode(.middle).help(key.fingerprint)
                            Button("Zapomenout otisk") { draft.hostKey = nil }
                        }
                    }
                    if draft.transport == .ftp || draft.transport == .webDAVHTTP {
                        Label("Tento protokol přenáší údaje a soubory bez šifrování.", systemImage: "lock.open")
                            .foregroundStyle(.secondary)
                    }
                }.formStyle(.columns)
            }.disabled(working)
            if !model.connectedTabs.isEmpty {
                Divider()
                ForEach(model.connectedTabs) { folder in
                    HStack {
                        Text(folder.location.display).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Button("Odpojit") { model.disconnect(folder) }.disabled(working || model.busy)
                    }
                }
            }
            if let error { Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.red).textSelection(.enabled) }
            HStack {
                if working { ProgressView().controlSize(.small); Text("Připojuji…") }
                Toggle("Uložit profil a heslo při připojení", isOn: $rememberConnection).disabled(working)
                Spacer()
                Button("Zavřít") { dismiss() }.keyboardShortcut(.cancelAction).disabled(working)
                Button("Uložit profil") { saveProfile() }.disabled(working)
                Button("Připojit") { beginConnection() }.keyboardShortcut(.defaultAction).disabled(working || model.busy)
            }
        }
        .padding(18).frame(width: 655)
        .onChange(of: selection) { _, value in load(value) }
        .onChange(of: draft.transport) { old, new in
            if port == String(old.defaultPort) { port = String(new.defaultPort) }
        }
        .onAppear {
            model.serverProfiles = ServerProfiles.load()
            if let suggestedProfile {
                draft = suggestedProfile
                port = String(suggestedProfile.port)
                return
            }
            let id = target.remote?.profile.id ?? model.serverProfiles.first?.id
            selection = id
            load(id)
        }
        .alert("Ověřit klíč serveru SFTP", isPresented: Binding(get: { hostTrust != nil }, set: { if !$0 { hostTrust = nil } }),
               presenting: hostTrust) { trust in
            Button("Důvěřovat a připojit") { connect(trust.profile, password: trust.password) }
            Button("Zrušit", role: .cancel) {}
        } message: { trust in
            Text("\(trust.profile.host):\(trust.profile.port)\n\n\(trust.profile.hostKey?.fingerprint ?? "")\n\nPorovnejte otisk s údaji správce serveru.")
        }
    }

    private func load(_ id: UUID?) {
        draft = model.serverProfiles.first(where: { $0.id == id }) ?? ServerProfile()
        port = String(draft.port)
        password = ""
        forgetPassword = false
        error = nil
    }

    private func prepare() throws -> (ServerProfile, String?, Bool) {
        var profile = draft
        profile.host = profile.host.trimmingCharacters(in: .whitespacesAndNewlines)
        if profile.host.hasPrefix("["), profile.host.hasSuffix("]") { profile.host = String(profile.host.dropFirst().dropLast()) }
        profile.username = profile.username.trimmingCharacters(in: .whitespacesAndNewlines)
        profile.name = profile.name.trimmingCharacters(in: .whitespacesAndNewlines)
        profile.port = Int(port) ?? 0
        if profile.transport.isWebDAV, profile.host.contains("://") {
            let scheme = profile.transport == .webDAVHTTP ? "http" : "https"
            guard let endpoint = URLComponents(string: profile.host), endpoint.scheme?.lowercased() == scheme,
                  let host = endpoint.host, endpoint.user == nil, endpoint.password == nil, endpoint.query == nil,
                  endpoint.fragment == nil else {
                throw CommanderError.message("Zadejte URL odpovídající vybranému protokolu, bez přihlašovacích údajů v adrese.")
            }
            profile.host = host.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
            profile.port = endpoint.port ?? profile.transport.defaultPort
            profile.webDAVBasePath = endpoint.path.isEmpty ? "/" : endpoint.path
        }
        profile.initialDirectory = try RemotePath.resolve(profile.initialDirectory)
        if profile.transport.isWebDAV { profile.webDAVBasePath = try RemotePath.resolve(profile.webDAVBasePath ?? "/") }
        try profile.validate()
        guard ServerProfile.validCredential(password) else { throw CommanderError.message("Heslo nelze použít.") }
        let stored = model.serverProfiles.first { $0.id == profile.id }
        let sameHost = stored.map { $0.host == profile.host && $0.port == profile.port && $0.transport == profile.transport } ?? false
        if !sameHost { profile.hostKey = nil }
        let useSaved = sameHost && stored?.username == profile.username && !forgetPassword
        let change = forgetPassword ? "" : !password.isEmpty ? password : useSaved ? nil : ""
        return (profile, change, useSaved)
    }

    private func saveProfile() {
        do {
            let (profile, change, _) = try prepare()
            try model.storeServer(profile, password: change)
            selection = profile.id
            load(profile.id)
        } catch { self.error = error.localizedDescription }
    }

    private func beginConnection() {
        do {
            let (profile, change, useSaved) = try prepare()
            let secret = try change ?? (useSaved ? ServerProfiles.password(for: profile.id) : "")
            error = nil
            if profile.transport == .sftp && profile.hostKey == nil {
                working = true
                Task {
                    defer { working = false }
                    do {
                        var trusted = profile
                        trusted.hostKey = try await Task.detached(priority: .userInitiated) { try SSHHostKey.scan(profile) }.value
                        hostTrust = HostTrust(profile: trusted, password: secret)
                    } catch { self.error = error.localizedDescription }
                }
            } else { connect(profile, password: secret) }
        } catch { self.error = error.localizedDescription }
    }

    private func connect(_ profile: ServerProfile, password: String) {
        working = true
        let session = RemoteSession(profile: profile, password: password)
        Task {
            defer { working = false }
            do {
                let items = try await Task.detached(priority: .userInitiated) { try session.list(profile.initialDirectory) }.value
                if rememberConnection { try model.storeServer(profile, password: password) }
                target.connect(session, path: profile.initialDirectory, items: items, showHidden: model.preferences.showHidden)
                model.message = "Připojeno k \(profile.host)."
                model.focusRequest += 1
                dismiss()
            } catch { self.error = error.localizedDescription }
        }
    }
}

struct RemoteEditsView: View {
    @Bindable var model: CommanderModel
    @Environment(\.dismiss) private var dismiss
    @State private var feedback: String?
    @State private var failed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Úpravy souborů na serveru").font(.title2.bold())
            Text("Uložte soubor v editoru a pak zvolte Nahrát změny.").foregroundStyle(.secondary)
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(model.remoteEdits, id: \.localURL) { edit in
                        HStack {
                            VStack(alignment: .leading) {
                                Text(edit.localURL.lastPathComponent).fontWeight(.medium)
                                Text(edit.session.profile.host + edit.remotePath).foregroundStyle(.secondary).lineLimit(1)
                            }.help(edit.localURL.path)
                            Spacer()
                            Button("Otevřít editor") { model.openRemoteEditor(edit) }
                            Button("Nahrát změny") {
                                Task {
                                    do { try await model.uploadRemoteEdit(edit); feedback = model.message; failed = false }
                                    catch { feedback = error.localizedDescription; failed = true }
                                }
                            }.disabled(model.busy || !model.isConnected(edit.session))
                                .help(model.isConnected(edit.session) ? "Uložit pracovní kopii na server." : "Nejdřív se znovu připojte k serveru.")
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            if model.busy { ProgressView().controlSize(.small) }
            if let feedback { Text(feedback).foregroundStyle(failed ? .red : .secondary).textSelection(.enabled) }
            Button("Zavřít") { dismiss() }.keyboardShortcut(.cancelAction)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }.padding(18).frame(width: 610, height: 280)
    }
}
