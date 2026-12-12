import AppKit
import CommanderCore
import SwiftUI

@main
struct CommanderApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var model = CommanderModel(queueStore: .applicationSupport)

    var body: some Scene {
        Window("Mac Commander", id: "commander") {
            CommanderView(model: model)
                .frame(minWidth: 1050, minHeight: 620)
                .onAppear { appDelegate.model = model }
        }
        .defaultSize(width: 1360, height: 840)
        .commands { CommanderCommands(model: model) }
        Window("Fronta přenosů", id: "transfer-queue") {
            TransferManagerView(model: model)
        }
        .defaultSize(width: 810, height: 460)
        Settings { PreferencesView(preferences: model.preferences, chooseEditor: model.chooseEditor) }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var menuObserver: NSObjectProtocol?
    weak var model: CommanderModel?
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let model, model.busy else { return .terminateNow }
        if model.transferCancellation != nil {
            model.terminateAfterTransfer = true
            model.cancelTransfer()
            return .terminateLater
        }
        model.message = "Počkejte na dokončení souborové operace."
        return .terminateCancel
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApplication.shared.setActivationPolicy(.regular)
        if let file = Bundle.main.object(forInfoDictionaryKey: "CFBundleIconFile") as? String,
           let resources = Bundle.main.resourceURL,
           let icon = NSImage(contentsOf: resources.appendingPathComponent(file)) {
            NSApplication.shared.applicationIconImage = icon
        }
        NSApplication.shared.activate(ignoringOtherApps: true)
        DispatchQueue.main.async { CommanderMenuOrder.apply() }
        menuObserver = NotificationCenter.default.addObserver(forName: NSMenu.didAddItemNotification, object: NSApp.mainMenu, queue: .main) { _ in
            Task { @MainActor in CommanderMenuOrder.apply() }
        }
    }
    func applicationDidBecomeActive(_ notification: Notification) { DispatchQueue.main.async { CommanderMenuOrder.apply() } }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationWillTerminate(_ notification: Notification) { model?.terminal?.stop() }
}

struct PreferencesView: View {
    @Bindable var preferences: Preferences
    let chooseEditor: () -> Void

    var body: some View {
        Form {
            Toggle("Zobrazovat skryté soubory", isOn: $preferences.showHidden)
            Toggle("Velikosti přesně v bajtech", isOn: $preferences.exactSizes)
            Toggle("Datum ve formátu RRRR-MM-DD HH:mm", isOn: $preferences.isoDates)
            LabeledContent("Editor pro F4") {
                VStack(alignment: .trailing) {
                    Picker("Výchozí editor", selection: $preferences.editorPath) {
                        ForEach(preferences.editors, id: \.self) { path in
                            Text(URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent).tag(path)
                        }
                    }.labelsHidden()
                    Button("Přidat aplikaci…", action: chooseEditor)
                    Button("Odebrat aktuální profil") {
                        let current = preferences.editorPath
                        let remaining = preferences.additionalEditors.filter { $0 != current }
                        preferences.additionalEditors = remaining
                        preferences.editorPath = remaining.first ?? "/System/Applications/TextEdit.app"
                    }.disabled(preferences.editors.count < 2)
                }
            }
            TextField("Limit rozbalení v GiB (0 = volné místo)", value: $preferences.archiveLimitGiB, format: .number)
            Text("Nastavení i otevřené složky se ukládají automaticky.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .formStyle(.grouped).frame(width: 490, height: 370)
    }
}
