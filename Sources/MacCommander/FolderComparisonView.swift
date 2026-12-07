import CommanderCore
import SwiftUI

struct FolderComparisonRequest: Identifiable {
    let id = UUID()
    let leftTab: UUID
    let rightTab: UUID
    let left: URL
    let right: URL
    let showHidden: Bool
}

@MainActor extension CommanderModel {
    var canCompareFolders: Bool { !busy && !singlePanel && tab.remote == nil && other.current.remote == nil && comparisonRequest == nil }

    func compareFolders() {
        guard canCompareFolders else { return }
        comparisonRequest = FolderComparisonRequest(leftTab: left.current.id, rightTab: right.current.id,
                                                     left: left.current.directory, right: right.current.directory,
                                                     showHidden: preferences.showHidden)
    }

    func canSelectDifferences(_ request: FolderComparisonRequest) -> Bool {
        !busy && !singlePanel &&
            left.current.id == request.leftTab && left.current.directory == request.left &&
            right.current.id == request.rightTab && right.current.directory == request.right &&
            preferences.showHidden == request.showHidden
    }

    func selectDifferences(_ differences: [FolderComparison.Row], from request: FolderComparisonRequest) -> Bool {
        guard canSelectDifferences(request) else { return false }
        let visibleLeft = left.current.visibleEntries
        let visibleRight = right.current.visibleEntries
        let leftNames = Set(differences.filter { $0.left != nil }.map(\.topLevelName))
        let rightNames = Set(differences.filter { $0.right != nil }.map(\.topLevelName))
        let leftMatches = visibleLeft.filter { leftNames.contains(Data($0.name.utf8)) }
        let rightMatches = visibleRight.filter { rightNames.contains(Data($0.name.utf8)) }
        left.current.selection = Set(leftMatches.map(\.url))
        right.current.selection = Set(rightMatches.map(\.url))
        left.current.cursorURL = leftMatches.first?.url
        right.current.cursorURL = rightMatches.first?.url
        left.current.parentSelected = false
        right.current.parentSelected = false
        message = "Vybrané rozdíly · vlevo \(leftMatches.count) · vpravo \(rightMatches.count)"
        return true
    }
}

struct FolderComparisonView: View {
    let model: CommanderModel
    let request: FolderComparisonRequest
    @Environment(\.dismiss) private var dismiss
    @State private var comparison: FolderComparison?
    @State private var failure: String?
    @State private var mode: FolderComparison.Mode = .metadata
    @State private var includeSubfolders = false
    @State private var progress = FolderComparison.Progress()
    @State private var worker: Task<FolderComparison, Error>?
    @State private var stopped = false
    @State private var loading = true
    @State private var showAll = false
    @State private var revision = 0
    @State private var selectedRow: Data?
    @State private var previewRow: FolderComparison.Row?

    private var differences: [FolderComparison.Row] {
        comparison?.rows.filter { $0.status.isDifference } ?? []
    }

    private var visibleRows: [FolderComparison.Row] {
        guard let comparison else { return [] }
        return showAll ? comparison.rows : comparison.rows.filter {
            $0.status.isDifference || $0.status == .readError || $0.status == .unchecked
        }
    }

    private var previewCandidate: FolderComparison.Row? {
        guard let selectedRow else { return nil }
        return visibleRows.first { $0.id == selectedRow && $0.filePair != nil }
    }

    var body: some View {
        Group {
            if let row = previewRow, let pair = row.filePair {
                TextFileDiffView(name: row.relativePath, left: pair.left, right: pair.right) { previewRow = nil }
            } else {
                overview
            }
        }
        .padding(22).frame(width: 880, height: 540)
        .onChange(of: mode) { _, _ in restart() }
        .onChange(of: includeSubfolders) { _, _ in restart() }
        .task(id: revision) { await compare() }
    }

    private var overview: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Porovnání složek").font(.title2.bold())
                Spacer()
                Picker("Porovnat", selection: $mode) {
                    Text("Údaje").tag(FolderComparison.Mode.metadata)
                    Text("Obsah souborů").tag(FolderComparison.Mode.contents)
                }
                .pickerStyle(.segmented).fixedSize().disabled(loading)
            }
            HStack(alignment: .top, spacing: 20) {
                location("Vlevo", request.left)
                location("Vpravo", request.right)
            }
            HStack {
                Toggle("Procházet podsložky", isOn: $includeSubfolders).disabled(loading)
                Spacer()
                Text(mode == .metadata ? "Velikost, čas změny a cíle odkazů" : "Obsah souborů a cíle odkazů")
                    .font(.caption).foregroundStyle(.secondary)
            }
            results
            HStack {
                Toggle("Zobrazit všechny položky", isOn: $showAll).disabled(comparison == nil)
                Spacer()
                if loading {
                    Button("Zastavit") { stopped = true; worker?.cancel() }.disabled(worker == nil || stopped)
                } else {
                    Button("Porovnat znovu", action: restart)
                }
                Button("Náhled rozdílů") { previewRow = previewCandidate }
                    .disabled(previewCandidate == nil)
                    .help("Vyberte dvojici běžných souborů pro náhled změn v textu.")
                Button(includeSubfolders ? "Vybrat položky a složky s rozdíly" : "Vybrat viditelné rozdíly") {
                    if model.selectDifferences(differences, from: request) { dismiss() }
                }.disabled(loading || differences.isEmpty || !model.canSelectDifferences(request))
                    .help("V panelech se vyberou viditelné položky. Rozdíl uvnitř podsložky označí její nejvyšší viditelnou složku na příslušné straně.")
                Button("Zavřít") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }
    }

    private func restart() {
        loading = true
        comparison = nil
        selectedRow = nil
        revision += 1
    }

    private func compare() async {
        let run = revision
        let throttle = TransferUpdates()
        failure = nil
        stopped = false
        progress = FolderComparison.Progress()
        let task = Task.detached(priority: .utility) { [request, mode, includeSubfolders] in
            try FolderComparison.read(left: request.left, right: request.right, showHidden: request.showHidden,
                                      mode: mode, includeSubfolders: includeSubfolders, progress: { value in
                guard throttle.shouldSend() else { return }
                Task { @MainActor in
                    if loading && revision == run { progress = value }
                }
            })
        }
        worker = task
        let result = await withTaskCancellationHandler {
            await task.result
        } onCancel: {
            task.cancel()
        }
        guard !Task.isCancelled, revision == run else { return }
        loading = false
        worker = nil
        if stopped || task.isCancelled { return }
        switch result {
        case .success(let value): comparison = value
        case .failure(let error): failure = error.localizedDescription
        }
    }

    @ViewBuilder private var results: some View {
        if loading {
            VStack(spacing: 10) {
                ProgressView(stopped ? "Zastavuji…" : "Porovnávám složky…")
                if progress.totalPairs > 0 {
                    Text("Páry souborů \(progress.completedPairs) / \(progress.totalPairs)")
                        .monospacedDigit()
                    if progress.fileBytes > 0 {
                        ProgressView(value: Double(progress.bytesCompared), total: Double(progress.fileBytes))
                            .frame(width: 220)
                    }
                } else if includeSubfolders, progress.scannedFolders > 0 {
                    Text("Prozkoumané páry složek \(progress.scannedFolders)")
                }
                Text(progress.currentName).lineLimit(1).truncationMode(.middle)
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if stopped {
            Text("Porovnání zastaveno.").frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let failure {
            Label(failure, systemImage: "exclamationmark.triangle")
                .foregroundStyle(.red).frame(maxHeight: .infinity, alignment: .topLeading).textSelection(.enabled)
        } else if let comparison {
            let rows = visibleRows
            let readErrors = comparison.rows.count { $0.status == .readError }
            let subfolders = comparison.rows.count { $0.status == .subfolders }
            let unchecked = comparison.rows.count { $0.status == .unchecked }
            if rows.isEmpty {
                Text(showAll ? "Složky jsou prázdné." : "Mezi porovnanými položkami nejsou rozdíly.")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Table(rows, selection: $selectedRow) {
                    TableColumn(includeSubfolders ? "Relativní cesta" : "Název") { row in
                        Text(row.relativePath).lineLimit(1).truncationMode(.middle).help(row.relativePath)
                    }.width(min: 140, ideal: 214)
                    TableColumn("Výsledek") { row in
                        Text(title(row.status)).help(row.readError ?? title(row.status))
                    }.width(min: 105, ideal: 145)
                    TableColumn("Vlevo") { row in details(row.left) }.width(min: 125, ideal: 210)
                    TableColumn("Vpravo") { row in details(row.right) }.width(min: 125, ideal: 210)
                }
            }
            Text("Rozdíly \(differences.count) · Chyby čtení \(readErrors) · Neprozkoumané páry podsložek \(subfolders) · Speciální páry \(unchecked)")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func location(_ label: String, _ url: URL) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.caption.weight(.semibold))
            Text(url.path).lineLimit(1).truncationMode(.middle).help(url.path).textSelection(.enabled)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func title(_ status: FolderComparison.Row.Status) -> String {
        switch status {
        case .onlyLeft: "Jen vlevo"
        case .onlyRight: "Jen vpravo"
        case .differentType: "Jiný druh"
        case .differentFile(size: true, date: true): "Jiná velikost i čas"
        case .differentFile(size: true, date: false): "Jiná velikost"
        case .differentFile(size: false, date: true): "Jiný čas"
        case .differentFile(size: false, date: false), .sameMetadata: "Shoda údajů"
        case .sameContent: "Shodný obsah"
        case .differentContent: "Jiný obsah"
        case .differentLink: "Jiný cíl odkazu"
        case .subfolders: "Podsložky"
        case .scannedFolder: "Prozkoumaná složka"
        case .unchecked: "Speciální položky"
        case .readError: "Chyba čtení"
        }
    }

    @ViewBuilder private func details(_ item: FolderComparison.Item?) -> some View {
        if let item {
            switch item.kind {
            case .file(let size, let modified):
                let info = "\(size.formatted()) B · \(modified.formatted(date: .numeric, time: .standard))"
                Text(info).lineLimit(1).help(info).monospacedDigit()
            case .directory: Text("Složka")
            case .link(let target): Text("→ \(target)").lineLimit(1).help(target)
            case .special: Text("Speciální položka")
            case .unreadable(let error): Text(error).lineLimit(1).help(error).foregroundStyle(.red)
            }
        } else {
            Text("—").foregroundStyle(.secondary)
        }
    }
}
