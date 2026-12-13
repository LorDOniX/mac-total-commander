import AppKit
import CommanderCore
import SwiftUI
#if COMMANDER_UPDATES
import Sparkle
#endif

@MainActor
final class CommanderWindows {
    let primary = CommanderModel(queueStore: .applicationSupport)
    private var secondary: [Int: CommanderModel] = [:]
    private var reserved: Set<Int> = []

    var all: [CommanderModel] { [primary] + Array(secondary.values) }

    func newSlot() -> Int {
        var slot = 1
        while reserved.contains(slot) { slot += 1 }
        reserved.insert(slot)
        return slot
    }

    func model(for slot: Int) -> CommanderModel {
        guard slot > 0 else { return primary }
        if let model = secondary[slot] { return model }
        let url = TransferQueueStore.applicationSupport.url.deletingLastPathComponent()
            .appendingPathComponent("transfer-queue-window-\(slot).json")
        let model = CommanderModel(queueStore: TransferQueueStore(url: url), windowSlot: slot)
        model.preferences = primary.preferences
        secondary[slot] = model
        return model
    }

    func appeared(_ slot: Int) { reserved.insert(slot) }
    func closed(_ slot: Int) { reserved.remove(slot) }
}

extension FocusedValues {
    @Entry var commanderWindow: CommanderModel?
}

extension OpenWindowAction {
    func showQueue(for model: CommanderModel) {
        if model.windowSlot == 0 { self(id: "transfer-queue") }
        else { self(id: "additional-queue", value: model.windowSlot) }
    }
}

@main
struct CommanderApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var windows = CommanderWindows()

    private func panels(_ slot: Int) -> some View {
        let model = windows.model(for: slot)
        return CommanderView(model: model)
            .frame(minWidth: 1050, minHeight: 620)
            .focusedSceneValue(\.commanderWindow, model)
            .onAppear { appDelegate.windows = windows; windows.appeared(slot) }
            .onDisappear { windows.closed(slot) }
    }

    var body: some Scene {
        Window("Mac Commander", id: "commander") { panels(0) }
            .defaultSize(width: 1360, height: 840)
            .commands { CommanderCommands(windows: windows) }
        WindowGroup("Mac Commander", id: "additional-panel", for: Int.self) { slot in
            panels(slot.wrappedValue)
        } defaultValue: { windows.newSlot() }
        .defaultSize(width: 1360, height: 840)
        .commands { CommanderCommands(windows: windows) }
        Window("Fronta přenosů", id: "transfer-queue") {
            TransferManagerView(model: windows.primary).focusedSceneValue(\.commanderWindow, windows.primary)
        }
        .defaultSize(width: 810, height: 460)
        .commands { CommanderCommands(windows: windows) }
        WindowGroup("Fronta přenosů", id: "additional-queue", for: Int.self) { slot in
            if let value = slot.wrappedValue {
                let owner = windows.model(for: value)
                TransferManagerView(model: owner).focusedSceneValue(\.commanderWindow, owner)
            }
        }
        .defaultSize(width: 810, height: 460)
        .commands { CommanderCommands(windows: windows) }
        Settings { PreferencesView(preferences: windows.primary.preferences, chooseEditor: windows.primary.chooseEditor) }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    #if COMMANDER_UPDATES
    private var updater: SPUStandardUpdaterController?
    #endif
    private var menuObserver: NSObjectProtocol?
    weak var windows: CommanderWindows?
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let working = windows?.all.filter(\.busy) ?? []
        guard let model = working.first else { return .terminateNow }
        if working.count == 1, model.transferCancellation != nil {
            model.terminateAfterTransfer = true
            model.cancelTransfer()
            return .terminateLater
        }
        model.mainWindow?.makeKeyAndOrderFront(nil)
        model.message = "Počkejte na dokončení souborových operací."
        return .terminateCancel
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        #if COMMANDER_UPDATES
        updater = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
        #endif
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
    func applicationWillTerminate(_ notification: Notification) { windows?.all.forEach { $0.terminal?.stop() } }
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
