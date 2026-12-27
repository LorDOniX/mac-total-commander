import CommanderCore
import SwiftUI

enum QuickViewContent: Hashable {
    case empty, file(URL), folder(URL), unavailable(String)
}

@MainActor extension CommanderModel {
    /// Only local files are shown; moving the cursor must never start a download.
    var quickViewContent: QuickViewContent {
        guard let item = cursorEntry else { return .empty }
        guard item.url.isFileURL else { return .unavailable("Soubor na serveru nebo v archivu zobrazíte klávesou F3.") }
        guard item.availability == .local else { return .unavailable("Soubor není stažený z cloudu.") }
        return item.isDirectory ? .folder(item.url) : .file(item.url)
    }

    func toggleQuickView() {
        quickView.toggle()
        focusRequest += 1
    }
}

/// Replaces the inactive panel and follows the cursor of the active one.
struct QuickViewPane: View {
    let model: CommanderModel
    @State private var shown = QuickViewContent.empty
    @State private var report: DirectorySizeReport?

    var body: some View {
        let target = model.other.current
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Label("Rychlý náhled", systemImage: "eye").fontWeight(.semibold)
                Text("Cíl: " + target.displayPath(target.directory)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    .help("Složka tohoto panelu zůstává cílem kopírování a přesunu.")
                Spacer(minLength: 0)
                Button { model.toggleQuickView() } label: { Image(systemName: "xmark") }
                    .buttonStyle(.plain).help("Zavřít rychlý náhled · ⌃Q").accessibilityLabel("Zavřít rychlý náhled")
            }
            .font(.system(size: 12)).padding(.horizontal, 7).frame(height: 28)
            content.frame(maxWidth: .infinity, maxHeight: .infinity).background(.white)
                .overlay(Rectangle().strokeBorder(CommanderStyle.border, lineWidth: 1).allowsHitTesting(false))
        }
        .background(CommanderStyle.chrome)
        .task(id: model.quickViewContent) { await show(model.quickViewContent) }
    }

    @ViewBuilder private var content: some View {
        switch shown {
        case .empty: ContentUnavailableView("Vyberte soubor nebo složku", systemImage: "eye")
        case .unavailable(let reason): ContentUnavailableView("Náhled není dostupný", systemImage: "eye.slash", description: Text(reason))
        case .file(let url): QuickLookPreview(url: url, autostarts: false)
        case .folder(let url):
            VStack(spacing: 10) {
                Image(systemName: "folder.fill").font(.system(size: 44)).foregroundStyle(CommanderStyle.folder)
                Text(url.lastPathComponent).font(.headline)
                if let report {
                    Text((report.incomplete ? "≥ " : "") + DisplayFormat.size(report.logicalBytes, exact: model.preferences.exactSizes))
                        .font(.title2).monospacedDigit()
                    // The measured folder itself is not one of its subfolders.
                    Text("Soubory: \(report.files) · Složky: \(max(0, report.directories - 1))").foregroundStyle(.secondary)
                } else { ProgressView("Počítám velikost…").controlSize(.small) }
            }.padding()
        }
    }

    private func show(_ content: QuickViewContent) async {
        // A held arrow key passes over files without loading them.
        guard (try? await Task.sleep(for: .milliseconds(150))) != nil else { return }
        report = nil
        shown = content
        guard case .folder(let url) = content else { return }
        let cancellation = DirectorySizeCancellation()
        let result = await withTaskCancellationHandler {
            await Task.detached(priority: .utility) { DirectorySizeService.measure([url], cancellation: cancellation) }.value
        } onCancel: { cancellation.cancel() }
        if !Task.isCancelled { report = result }
    }
}
