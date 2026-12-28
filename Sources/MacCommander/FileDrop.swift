import AppKit
import CommanderCore
import SwiftUI
import UniformTypeIdentifiers

@MainActor
extension CommanderModel {
    var canReceiveFileDrop: Bool {
        canAddTransfer && mainWindow?.sheets.isEmpty != false
    }

    func canReceiveFileDrop(at destination: URL) -> Bool {
        guard canReceiveFileDrop else { return false }
        if destination.isFileURL { return true }
        return connectedTabs.contains { $0.remote?.url("/").host == destination.host && $0.remote?.isReadOnly == false } && !busy
    }

    func receiveFileDrop(_ sources: [URL], to destination: URL) {
        guard canReceiveFileDrop(at: destination) else { message = "Přetažení do této složky teď není dostupné."; return }
        if !destination.isFileURL {
            copyFiles(sources, to: destination)
            return
        }
        do {
            let plan = try FileDropPlan(sources: sources, destination: destination)
            let folder = try DirectoryReader.directory(at: plan.destination.path, relativeTo: plan.destination)
            copyFiles(plan.sources, to: folder)
        } catch { alertMessage = error.localizedDescription }
    }

    /// Shared by paste and drop, so collision handling and cancellation stay identical.
    func copyFiles(_ sources: [URL], to destination: URL) {
        guard canAddTransfer, !sources.isEmpty else { return }
        if !destination.isFileURL {
            guard !busy, destination.scheme == "commander-remote", sources.allSatisfy({
                $0.isFileURL && ($0.host == nil || $0.host == "" || $0.host == "localhost") && !$0.path.utf8.contains(0)
            }), let session = connectedTabs.compactMap(\.remote).first(where: { $0.url("/").host == destination.host }),
                  !session.isReadOnly else { return }
            run("Kopírování na server") {
                try RemoteFiles.transfer(sources.map(FileLocation.local), to: .remote(session, destination.path),
                                         kind: .copy, collision: .skip)
            }
            return
        }
        startMergingTransfer(sources, to: destination, kind: .copy, collision: .ask)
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
        model.canReceiveFileDrop(at: destination) && info.hasItemsConforming(to: [UTType.fileURL])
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

struct DraggableFileTile<Content: View>: View {
    let url: URL
    let folder: Bool
    let model: CommanderModel
    @ViewBuilder let content: () -> Content
    @State private var targeted = false

    var body: some View {
        if folder {
            dragSource
                .onDrop(of: [UTType.fileURL], delegate: PanelFileDrop(model: model, destination: url, targeted: $targeted))
                .overlay {
                    if targeted {
                        RoundedRectangle(cornerRadius: 8).strokeBorder(CommanderStyle.blue, lineWidth: 3).allowsHitTesting(false)
                    }
                }
        } else { dragSource }
    }

    @ViewBuilder private var dragSource: some View {
        if url.isFileURL {
            content().onDrag { NSItemProvider(object: url as NSURL) }
        } else { content() }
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
