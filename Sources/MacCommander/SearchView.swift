import CommanderCore
import SwiftUI

struct SearchView: View {
    let root: URL
    let reveal: (URL) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var includeHidden = false
    @State private var showFilters = false
    @State private var nameMode: SearchCriteria.NameMode = .contains
    @State private var kind: SearchCriteria.Kind = .any
    @State private var minimumSize = ""
    @State private var maximumSize = ""
    @State private var unit: SizeUnit = .kib
    @State private var hasStartDate = false
    @State private var hasEndDate = false
    @State private var startDate = Date()
    @State private var endDate = Date()
    @State private var content = ""
    @State private var contentCaseSensitive = false
    @State private var useSpotlight = false
    @State private var saveSearch = false
    @State private var searchName = ""
    @AppStorage("savedSearches") private var savedData = Data()
    @State private var results: [FileEntry] = []
    @State private var textMatches: [URL: SearchReport.TextMatch] = [:]
    @State private var task: Task<SearchReport, Error>?
    @State private var generation = UUID()
    @State private var searching = false
    @State private var status = "Hledání prochází i podsložky."

    private struct SavedSearch: Identifiable, Codable {
        let id: UUID
        let title: String
        let criteria: SearchCriteria
        let showHidden: Bool
        let spotlight: Bool
    }

    private var saved: [SavedSearch] { (try? JSONDecoder().decode([SavedSearch].self, from: savedData)) ?? [] }

    private enum SizeUnit: Int64, CaseIterable {
        case bytes = 1, kib = 1_024, mib = 1_048_576, gib = 1_073_741_824
        var title: String {
            switch self {
            case .bytes: "B"
            case .kib: "KiB"
            case .mib: "MiB"
            case .gib: "GiB"
            }
        }
    }

    private var hasFilters: Bool {
        kind != .any || hasStartDate || hasEndDate || !content.isEmpty ||
            !minimumSize.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
            !maximumSize.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var canSearch: Bool {
        let hasName = !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return useSpotlight ? hasName && content.isEmpty && nameMode == .contains : hasFilters || hasName
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("Hledat soubory", systemImage: "magnifyingglass").font(.title2.bold())
                Spacer()
                Button("Zavřít") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            Text(root.path).font(.system(.caption, design: .monospaced)).foregroundStyle(.secondary).textSelection(.enabled)
            HStack {
                TextField("Název souboru nebo složky", text: $query,
                          prompt: Text(verbatim: nameMode == .mask ? "Maska, např. *.txt;*.md" : "Část názvu souboru nebo složky"))
                    .textFieldStyle(.roundedBorder).onSubmit(startSearch).disabled(searching)
                Toggle("Skryté", isOn: $includeHidden).toggleStyle(.checkbox).disabled(searching)
                if searching {
                    Button("Zastavit") { stopSearch() }
                } else {
                    Button("Hledat", action: startSearch).buttonStyle(.borderedProminent).disabled(!canSearch)
                }
            }
            DisclosureGroup(hasFilters || nameMode == .mask ? "Rozšířené filtry (aktivní)" : "Rozšířené filtry", isExpanded: $showFilters) {
                filters.padding(.top, 8).disabled(searching)
            }
            HStack {
                Toggle("Použít Spotlight", isOn: $useSpotlight).disabled(searching)
                    .help("Hledá část názvu v indexovaných místech. Podporuje typ, velikost a datum.")
                Spacer()
                Menu("Uložené dotazy") {
                    Button("Uložit aktuální dotaz…") { searchName = query; saveSearch = true }.disabled(!canSearch)
                    ForEach(saved) { search in
                        Menu(search.title) {
                            Button("Načíst do formuláře") { load(search) }
                            Button("Odebrat", role: .destructive) { persist(saved.filter { $0.id != search.id }) }
                        }
                    }
                }.fixedSize().disabled(searching)
            }
            List(results) { item in
                HStack(spacing: 10) {
                    FileIcon(item: item, size: 24)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.name).fontWeight(.medium)
                        Text(item.url.deletingLastPathComponent().path).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        if let match = textMatches[item.url] {
                            Text("Řádek \(match.line) · \(match.snippet)")
                                .font(.system(.caption, design: .monospaced))
                                .lineLimit(1).textSelection(.enabled)
                        }
                    }
                    Spacer()
                    Button("Přejít") { reveal(item.url) }
                }.padding(.vertical, 3)
            }.listStyle(.bordered)
            HStack {
                if searching { ProgressView().controlSize(.small) }
                Text(status).font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(22).frame(width: 780, height: 560)
        .alert("Uložit dotaz", isPresented: $saveSearch) {
            TextField("Název dotazu", text: $searchName)
            Button("Uložit") { storeSearch() }
            Button("Zrušit", role: .cancel) {}
        }
        .onDisappear { stopSearch() }
    }

    private var filters: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 18) {
                Picker("Název", selection: $nameMode) {
                    Text("Část názvu").tag(SearchCriteria.NameMode.contains)
                    Text("Maska").tag(SearchCriteria.NameMode.mask)
                }.fixedSize()
                Picker("Typ", selection: $kind) {
                    Text("Všechny položky").tag(SearchCriteria.Kind.any)
                    Text("Soubory").tag(SearchCriteria.Kind.files)
                    Text("Složky").tag(SearchCriteria.Kind.directories)
                    Text("Symbolické odkazy").tag(SearchCriteria.Kind.links)
                }.fixedSize()
            }
            HStack(spacing: 8) {
                Text("Velikost souboru")
                TextField("Od", text: $minimumSize).accessibilityLabel("Minimální velikost")
                TextField("Do", text: $maximumSize).accessibilityLabel("Maximální velikost")
                Picker("Jednotka velikosti", selection: $unit) {
                    ForEach(SizeUnit.allCases, id: \.self) { Text($0.title).tag($0) }
                }.labelsHidden().fixedSize()
                Spacer()
            }.textFieldStyle(.roundedBorder)
            HStack(spacing: 10) {
                Toggle("Změněno od", isOn: $hasStartDate)
                DatePicker("První den", selection: $startDate, displayedComponents: .date).labelsHidden().disabled(!hasStartDate)
                Toggle("do", isOn: $hasEndDate).accessibilityLabel("Změněno do")
                DatePicker("Poslední den", selection: $endDate, displayedComponents: .date).labelsHidden().disabled(!hasEndDate)
            }.toggleStyle(.checkbox)
            HStack(spacing: 10) {
                TextField("Text v souboru", text: $content).textFieldStyle(.roundedBorder)
                    .help("Hledá po řádcích v textových souborech UTF-8 do 8 MiB.")
                    .onSubmit(startSearch)
                Toggle("Rozlišovat velikost písmen", isOn: $contentCaseSensitive).toggleStyle(.checkbox)
                    .disabled(content.isEmpty)
            }
        }
    }

    private func size(_ input: String) throws -> Int64? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return nil }
        let message = CommanderError.message("Velikost zadejte jako celé nezáporné číslo ve zvolené jednotce.")
        guard let value = Int64(trimmed), value >= 0 else { throw message }
        let bytes = value.multipliedReportingOverflow(by: unit.rawValue)
        guard !bytes.overflow else { throw message }
        return bytes.partialValue
    }

    private func makeCriteria() throws -> SearchCriteria {
        let calendar = Calendar.current
        var criteria = SearchCriteria()
        criteria.name = query
        criteria.nameMode = nameMode
        criteria.kind = kind
        criteria.content = content
        criteria.contentCaseSensitive = contentCaseSensitive
        criteria.minimumBytes = try size(minimumSize)
        criteria.maximumBytes = try size(maximumSize)
        if hasStartDate { criteria.modifiedOnOrAfter = calendar.startOfDay(for: startDate) }
        if hasEndDate {
            guard let nextDay = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: endDate)) else {
                throw CommanderError.message("Koncové datum nelze použít.")
            }
            criteria.modifiedBefore = nextDay
        }
        return criteria
    }

    private func startSearch() {
        guard canSearch, !searching else { return }
        let criteria: SearchCriteria
        do {
            criteria = try makeCriteria()
        } catch {
            results = []
            textMatches = [:]
            status = error.localizedDescription
            return
        }
        task?.cancel()
        let token = UUID()
        generation = token
        results = []
        textMatches = [:]
        searching = true
        status = "Prohledávání…"
        let searchRoot = root, hidden = includeHidden, spotlight = useSpotlight
        let worker = Task.detached(priority: .userInitiated) {
            if spotlight { return try SearchService.spotlight(in: searchRoot, criteria: criteria, showHidden: hidden) }
            return try SearchService.search(in: searchRoot, criteria: criteria, showHidden: hidden)
        }
        task = worker
        Task { @MainActor in
            do {
                let report = try await worker.value
                guard generation == token else { return }
                results = DirectoryReader.sorted(report.matches, by: .name, ascending: true)
                textMatches = report.textMatches
                status = (spotlight ? "Spotlight · " : "") + "Nalezeno: \(results.count)" + (report.reachedLimit ? " · Dosažen limit 2 000, upřesněte filtry." : "") +
                    (report.skippedDirectories > 0 ? " · Nepřístupné položky: \(report.skippedDirectories)" : "") +
                    (report.skippedContents > 0 ? " · Vynecháno kvůli formátu nebo velikosti nad 8 MiB: \(report.skippedContents)" : "")
            } catch {
                guard generation == token else { return }
                status = error is CancellationError ? "Hledání zastaveno." : error.localizedDescription
            }
            searching = false
            task = nil
        }
    }

    private func persist(_ searches: [SavedSearch]) {
        if let data = try? JSONEncoder().encode(searches) { savedData = data }
    }

    private func storeSearch() {
        let title = searchName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        do {
            let search = SavedSearch(id: UUID(), title: title, criteria: try makeCriteria(), showHidden: includeHidden, spotlight: useSpotlight)
            persist(saved.filter { $0.title != title } + [search])
        } catch { status = error.localizedDescription }
    }

    private func load(_ search: SavedSearch) {
        let criteria = search.criteria
        query = criteria.name
        nameMode = criteria.nameMode
        kind = criteria.kind
        minimumSize = criteria.minimumBytes.map { String($0) } ?? ""
        maximumSize = criteria.maximumBytes.map { String($0) } ?? ""
        unit = .bytes
        hasStartDate = criteria.modifiedOnOrAfter != nil
        if let first = criteria.modifiedOnOrAfter { startDate = first }
        hasEndDate = criteria.modifiedBefore != nil
        if let last = criteria.modifiedBefore { endDate = Calendar.current.date(byAdding: .day, value: -1, to: last) ?? last }
        content = criteria.content
        contentCaseSensitive = criteria.contentCaseSensitive
        includeHidden = search.showHidden
        useSpotlight = search.spotlight
        showFilters = hasFilters || nameMode == .mask
        results = []
        textMatches = [:]
        status = "Načten dotaz \(search.title)"
    }

    private func stopSearch() {
        task?.cancel()
        task = nil
        generation = UUID()
        searching = false
        status = "Hledání zastaveno."
    }
}
