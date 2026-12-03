import AppKit
import CommanderCore
import SwiftUI
import UniformTypeIdentifiers

@MainActor
extension CommanderModel {
    var canReceiveFileDrop: Bool {
        canAddTransfer && mainWindow?.sheets.isEmpty != false
    }

    func receiveFileDrop(_ sources: [URL], to destination: URL) {
        guard canReceiveFileDrop else { message = "Přetažení teď není dostupné. Počkejte na dokončení operace nebo zavřete dialog."; return }
        do {
            let plan = try FileDropPlan(sources: sources, destination: destination)
            let folder = try DirectoryReader.directory(at: plan.destination.path, relativeTo: plan.destination)
            copyFiles(plan.sources, to: folder)
        } catch { alertMessage = error.localizedDescription }
    }

    /// Shared by paste and drop, so collision handling and cancellation stay identical.
    func copyFiles(_ sources: [URL], to destination: URL) {
        guard canAddTransfer, !sources.isEmpty else { return }
        var collision: TransferCollision = .skip
        if sources.contains(where: { FileOperations.exists(destination.appendingPathComponent($0.lastPathComponent)) }) {
            let alert = NSAlert()
            alert.messageText = "V cíli už existují položky stejného názvu"
            alert.informativeText = "Počet položek: \(sources.count)\nCíl: \(destination.path)\n\nVolba pro celou dávku při shodě názvu:"
            alert.addButton(withTitle: "Přeskočit existující")
            alert.addButton(withTitle: "Ponechat obě")
            alert.addButton(withTitle: "Zrušit")
            let response = alert.runModal()
            guard response == .alertFirstButtonReturn || response == .alertSecondButtonReturn else { return }
            collision = response == .alertFirstButtonReturn ? .skip : .keepBoth
        }
        startTransfer(sources, to: destination, kind: .copy, collision: collision)
    }
}

/// Both panel views receive providers asynchronously; retain the destination from
/// the moment of drop, even if the user subsequently switches tabs.
@MainActor
private final class PendingFileDrop {
    private weak var model: CommanderModel?
    private let destination: URL
    private var results: [Int: URL] = [:]
    private var failed = false
    private var remaining: Int

    init(model: CommanderModel, destination: URL, count: Int) {
        self.model = model; self.destination = destination; remaining = count
    }
    func finish(index: Int, url: URL?) {
        if let url { results[index] = url } else { failed = true }
        remaining -= 1
        guard remaining == 0, let model else { return }
        guard !failed else { model.alertMessage = "Některé přetažené položky neobsahují dostupnou cestu k souboru. Nic nebylo zkopírováno."; return }
        model.receiveFileDrop(results.sorted { $0.key < $1.key }.map(\.value), to: destination)
    }
}

struct PanelFileDrop: DropDelegate {
    let model: CommanderModel
    let destination: URL
    @Binding var targeted: Bool

    func validateDrop(info: DropInfo) -> Bool {
        model.canReceiveFileDrop && info.hasItemsConforming(to: [UTType.fileURL])
    }
    func dropEntered(info: DropInfo) { targeted = validateDrop(info: info) }
    func dropExited(info: DropInfo) { targeted = false }
    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: validateDrop(info: info) ? .copy : .forbidden)
    }
    func performDrop(info: DropInfo) -> Bool {
        targeted = false
        guard validateDrop(info: info) else { return false }
        return model.loadFileDrop(info.itemProviders(for: [UTType.fileURL]), to: destination)
    }
}

@MainActor extension CommanderModel {
    func loadFileDrop(_ providers: [NSItemProvider], to destination: URL) -> Bool {
        guard canReceiveFileDrop, !providers.isEmpty else { return false }
        let pending = PendingFileDrop(model: self, destination: destination, count: providers.count)
        for (index, provider) in providers.enumerated() {
            guard provider.canLoadObject(ofClass: NSURL.self) else { pending.finish(index: index, url: nil); continue }
            _ = provider.loadObject(ofClass: NSURL.self) { value, _ in
                let url = value as? URL
                Task { @MainActor in pending.finish(index: index, url: url) }
            }
        }
        return true
    }
}
