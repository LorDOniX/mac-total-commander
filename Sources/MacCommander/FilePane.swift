import AppKit
import CommanderCore
import SwiftUI
import UniformTypeIdentifiers

struct FilePane: View {
    @Bindable var model: CommanderModel
    @Bindable var pane: PaneState
    let isLeft: Bool
    var isActive: Bool { model.activeLeft == isLeft }

    var body: some View {
        VStack(spacing: 0) {
            FolderContents(model: model, tab: pane.current, isLeft: isLeft, isActive: isActive, showTabs: pane.tabs.count > 1 || pane.tabs.contains(where: { $0.pinned })) { tabStrip }
                .id(pane.current.id)
        }
        .simultaneousGesture(TapGesture().onEnded { model.activeLeft = isLeft })
    }

    private var tabStrip: some View {
        HStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 0) {
                    ForEach(pane.tabs) { tab in
                        HStack(spacing: 6) {
                            Button {
                                pane.selectedID = tab.id
                                model.activeLeft = isLeft
                                tab.refresh(showHidden: model.preferences.showHidden)
                            } label: {
                                let title = (tab.displayPath(tab.directory) as NSString).lastPathComponent
                                Text(title.isEmpty ? "/" : title)
                                    .lineLimit(1).frame(maxWidth: 140)
                            }
                            if tab.pinned {
                                Image(systemName: "pin.fill").font(.system(size: 10)).foregroundStyle(CommanderStyle.folder)
                                    .help("Připnutý tab je chráněný před zavřením.")
                            } else if pane.tabs.count > 1 {
                                Button { model.activeLeft = isLeft; pane.closeTab(tab.id) } label: { Image(systemName: "xmark").font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary) }
                                    .help("Zavřít tab")
                            }
                        }
                        .buttonStyle(.plain).font(.system(size: 12, weight: .medium))
                        .padding(.horizontal, 10).frame(height: 25)
                        .background(pane.selectedID == tab.id ? Color.white : Color(white: 0.87), in: RoundedRectangle(cornerRadius: 5))
                        .overlay(alignment: .trailing) { if pane.selectedID != tab.id { Rectangle().fill(Color.gray.opacity(0.25)).frame(width: 1, height: 15) } }
                        .help(tab.displayPath(tab.directory))
                        .contextMenu {
                            Button(tab.pinned ? "Odepnout tab" : "Připnout tab") { model.activeLeft = isLeft; tab.pinned.toggle() }
                            Button("Zavřít tab") { model.activeLeft = isLeft; pane.closeTab(tab.id) }.disabled(pane.tabs.count == 1 || tab.pinned)
                            Button("Zavřít ostatní nepřipnuté taby") { model.activeLeft = isLeft; pane.closeOtherTabs(keeping: tab.id) }.disabled(pane.tabs.count == 1)
                        }
                    }
                }
            }
            Button {
                model.activeLeft = isLeft
                pane.addTab(showHidden: model.preferences.showHidden)
            } label: { Image(systemName: "plus").frame(width: 25, height: 25) }.buttonStyle(.plain).help("Nový tab · ⌘T")
        }.background(Color(white: 0.87), in: RoundedRectangle(cornerRadius: 5)).padding(.horizontal, 8).padding(.bottom, 4)
    }
}

struct FolderContents<TabBar: View>: View {
    @Bindable var model: CommanderModel
    @Bindable var tab: FolderTab
    let isLeft: Bool
    let isActive: Bool
    let showTabs: Bool
    @ViewBuilder var tabBar: () -> TabBar
    @State private var path = ""
    @FocusState private var filesFocused: Bool
    @FocusState private var filterFocused: Bool
    @FocusState private var pathFocused: Bool
    @State private var gridAnchor: URL?
    @State private var fileDropTargeted = false

    var body: some View {
        VStack(spacing: 0) {
            pathBar
            if showTabs { tabBar() }
            if tab.filterVisible || !tab.query.isEmpty { filterBar }
            if tab.recursiveFiles {
                HStack {
                    Label("Soubory včetně podsložek", systemImage: "list.bullet.indent")
                    if tab.recursiveSkipped > 0 {
                        Text("Nedostupné položky: \(tab.recursiveSkipped)").foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Zavřít") { activate(); model.toggleRecursiveFiles() }
                        .accessibilityLabel("Vypnout rekurzivní výpis souborů")
                }.font(.system(size: 12)).padding(.horizontal, 8).padding(.bottom, 4)
            }
            HStack(spacing: 0) {
                if tab.folderTreeVisible {
                    FolderTreeView(tab: tab, showHidden: model.preferences.showHidden) { directory in
                        navigate(directory)
                        model.focusRequest += 1
                    }.frame(width: 170)
                    Divider()
                }
                listing.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            if model.preferences.showStatusBar { footer }
        }
        .background(CommanderStyle.chrome)
        .onAppear { path = tab.displayPath(tab.directory) }
        .onDisappear {
            tab.gridFocused = false
            tab.endNameSearch()
        }
        .onChange(of: isActive) { _, active in if !active { tab.endNameSearch() } }
        .onChange(of: pathFocused) { _, focused in if focused { tab.endNameSearch() } }
        .onChange(of: filterFocused) { _, focused in if focused { tab.endNameSearch() } }
        .onChange(of: tab.directory) { _, value in
            path = tab.displayPath(value)
            gridAnchor = nil
        }
        .onChange(of: tab.query) { _, _ in tab.selection.formIntersection(Set(tab.visibleEntries.map(\.url))); tab.keepCursorVisible() }
        .onChange(of: model.focusRequest) { _, _ in if isActive { filesFocused = true } }
        .onChange(of: filesFocused) { _, value in if value { activate() } }
        .onChange(of: model.pathFocusRequest) { _, _ in
            if isActive {
                pathFocused = true
                DispatchQueue.main.async {
                    guard pathFocused, model.activeLeft == isLeft else { return }
                    (NSApp.keyWindow?.firstResponder as? NSTextView)?.selectAll(nil)
                }
            }
        }
        .onChange(of: tab.filterVisible) { _, value in
            if value { filterFocused = true }
            else { tab.query = ""; model.focusRequest += 1 }
        }
    }

    private var footer: some View {
        let (marked, all) = tab.totals
        let exact = model.preferences.exactSizes
        return Text("\(DisplayFormat.size(marked.bytes, exact: exact)) / \(DisplayFormat.size(all.bytes, exact: exact)) · soubory \(marked.files) / \(all.files) · složky \(marked.folders) / \(all.folders)")
            .font(.system(size: 11)).monospacedDigit().lineLimit(1)
            .frame(maxWidth: .infinity, minHeight: 20, alignment: .leading).padding(.horizontal, 7)
            .help("Označené / všechny položky. Obsah složek se započítá, když ho spočítáte mezerníkem.")
            .accessibilityLabel("Označeno \(DisplayFormat.size(marked.bytes, exact: exact)) z \(DisplayFormat.size(all.bytes, exact: exact)), soubory \(marked.files) z \(all.files), složky \(marked.folders) z \(all.folders)")
    }

    @ViewBuilder private var listing: some View {
        if let error = tab.error {
            ContentUnavailableView {
                Label("Složku nelze načíst", systemImage: "folder.badge.questionmark")
            } description: { Text(error + "\n\nNačtení automaticky zopakujeme, jakmile bude složka opět dostupná.") } actions: {
                Button("Zkusit znovu") { tab.refresh(showHidden: model.preferences.showHidden) }
                Button("Domů") { navigate(FileManager.default.homeDirectoryForCurrentUser) }
            }
        } else {
            Group {
                if tab.iconView && !tab.recursiveFiles { iconGrid } else { fileTable }
            }
            .overlay(Rectangle().strokeBorder(CommanderStyle.border, lineWidth: 1))
            .overlay {
                if tab.loading && tab.entries.isEmpty {
                    ProgressView("Načítání složky…").font(.caption).allowsHitTesting(false)
                } else if tab.visibleEntries.isEmpty {
                    let description = tab.query.isEmpty
                        ? model.preferences.keyLabel(for: .folder).map { "\($0) vytvoří novou složku." } ?? "Novou složku vytvoříte v nabídce File."
                        : "Zkuste jiný název nebo hledání v podsložkách."
                    ContentUnavailableView(tab.query.isEmpty ? "Prázdná složka" : "Žádná shoda",
                                           systemImage: tab.query.isEmpty ? "folder" : "magnifyingglass", description: Text(description))
                        .allowsHitTesting(false)
                }
            }
        }
    }

    private var locationMenu: some View {
        Menu {
                Menu("Oblíbené složky") { FavoritesMenuContents(model: model, folder: tab, isLeft: isLeft) }
                Divider()
                Button("Domů") { navigate(FileManager.default.homeDirectoryForCurrentUser) }
                ForEach([("Plocha", "Desktop"), ("Dokumenty", "Documents"), ("Stažené", "Downloads")], id: \.1) { title, folder in
                    Button(title) { navigate(FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(folder)) }
                }
                Divider()
                Button("Kořen disku /") { navigate(URL(fileURLWithPath: "/")) }
                ForEach(FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: nil, options: [.skipHiddenVolumes]) ?? [], id: \.self) { volume in
                    Button(volume.lastPathComponent) { navigate(volume) }
                }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "folder.fill").foregroundStyle(CommanderStyle.folder)
                Text(locationName).lineLimit(1).font(.system(size: 12, weight: .semibold))
            }.padding(.horizontal, 8).frame(height: 26).background(Color(white: isActive ? 0.86 : 0.89), in: RoundedRectangle(cornerRadius: 5))
        }.menuStyle(.borderlessButton).fixedSize().frame(maxWidth: 155).help(isLeft ? "Místa a disky · ⌥F1" : "Místa a disky · ⌥F2")
            .background(DriveMenuAnchor(model: model, isLeft: isLeft))
    }

    private var locationName: String {
        if let remote = tab.remote { return remote.profile.name.isEmpty ? remote.profile.host : remote.profile.name }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        if tab.directory.path == home || tab.directory.path.hasPrefix(home + "/") { return NSUserName() }
        return (try? tab.directory.resourceValues(forKeys: [.volumeNameKey]).volumeName) ?? "/"
    }

    private var pathBar: some View {
        HStack(spacing: 8) {
            locationMenu
            if tab.remote != nil && tab.remote?.archiveURL == nil {
                Button { model.disconnect(tab) } label: { Image(systemName: "eject") }
                    .buttonStyle(.plain).help("Odpojit server").accessibilityLabel("Odpojit server").disabled(model.busy)
            }
            TextField("Cesta ke složce", text: $path)
                .focused($pathFocused)
                .font(.system(size: 13, weight: .medium, design: .monospaced)).textFieldStyle(.plain)
                .padding(.horizontal, 4).frame(height: 23).background(Color.white)
                .overlay(Rectangle().strokeBorder(Color(white: isActive ? 0.65 : 0.78)))
                .onSubmit {
                    do { navigate(try tab.resolveDirectory(path)); pathFocused = false; filesFocused = true; model.focusRequest += 1 }
                    catch { model.alertMessage = error.localizedDescription }
                }
                .onExitCommand { path = tab.displayPath(tab.directory); pathFocused = false; model.focusRequest += 1 }
                .help("Zadejte absolutní cestu, relativní cestu nebo ~ a stiskněte Enter.")
            if isActive && !tab.namePrefix.isEmpty {
                HStack(spacing: 5) {
                    Image(systemName: "magnifyingglass")
                    Text(verbatim: tab.namePrefix).lineLimit(1).truncationMode(.head)
                    if !tab.nameMatched { Text("Bez shody").foregroundStyle(.secondary) }
                }
                .font(.system(size: 12, weight: .medium))
                .padding(.horizontal, 6).frame(maxWidth: 200, minHeight: 23, alignment: .leading)
                .background(Color.accentColor.opacity(0.10), in: RoundedRectangle(cornerRadius: 4))
                .accessibilityElement(children: .combine)
                .help("Backspace smaže znak, Esc ukončí hledání, Enter otevře položku.")
            }
            if tab.loading { ProgressView().controlSize(.mini) }
            if !showTabs {
                Button { activate(); (isLeft ? model.left : model.right).addTab(showHidden: model.preferences.showHidden) } label: { Image(systemName: "plus").font(.system(size: 10)).frame(width: 16, height: 23) }.buttonStyle(.plain).help("Nový tab · ⌘T")
            }
        }
        .padding(.horizontal, 5).frame(height: 28)
    }

    private var filterBar: some View {
        HStack(spacing: 7) {
            Image(systemName: "line.3.horizontal.decrease").foregroundStyle(.secondary)
            TextField("Filtrovat tuto složku…", text: Binding(get: { tab.query }, set: { activate(); tab.query = $0 }))
                .textFieldStyle(.plain).font(.system(size: 12)).focused($filterFocused)
                .onAppear { DispatchQueue.main.async { filterFocused = true } }
                .onExitCommand { tab.query = ""; tab.filterVisible = false }
            Button { tab.query = ""; tab.filterVisible = false } label: { Image(systemName: "xmark") }.buttonStyle(.plain).foregroundStyle(.secondary).help("Zavřít filtr")
            Menu {
                ForEach(SortField.allCases, id: \.self) { field in Button(field.title) { activate(); tab.setSort(field) } }
                Divider()
                Button(tab.ascending ? "Řadit sestupně" : "Řadit vzestupně") { activate(); tab.ascending.toggle() }
            } label: { Text(tab.sort.title); Image(systemName: tab.ascending ? "arrow.up" : "arrow.down") }
                .font(.system(size: 11)).menuStyle(.borderlessButton).fixedSize()
        }.padding(.horizontal, 9).frame(height: 26)
    }

    private var fileTable: some View {
        CommanderFileTable(model: model, tab: tab, isLeft: isLeft, snapshot: .init(model: model, tab: tab, isLeft: isLeft))
    }

    private var gridParent: URL? {
        guard model.preferences.showParent, tab.hasParentDirectory else { return nil }
        return tab.parentDirectory
    }

    private var iconGrid: some View {
        GeometryReader { geometry in
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 10)], spacing: 12) {
                        if let parent = gridParent { parentTile(parent) }
                        ForEach(tab.visibleEntries) { item in
                            fileTile(item)
                        }
                    }.padding(14)
                }
                .background(Color.white)
                .onDrop(of: [UTType.fileURL], delegate: PanelFileDrop(model: model, destination: tab.directory, targeted: $fileDropTargeted))
                .overlay { if fileDropTargeted { Rectangle().strokeBorder(CommanderStyle.blue, lineWidth: 3).allowsHitTesting(false) } }
                .help("Přetažení kopíruje do zvýrazněné složky.")
                .focusable().focused($filesFocused)
                .onChange(of: filesFocused, initial: true) { _, focused in tab.gridFocused = focused }
                .onDisappear { tab.gridFocused = false }
                .onChange(of: tab.iconView, initial: true) { _, iconView in
                    if iconView && isActive { filesFocused = true }
                }
                .onChange(of: tab.cursorURL) { _, value in if let value { proxy.scrollTo(value) } }
                .onChange(of: tab.parentSelected) { _, selected in
                    if selected, let parent = gridParent { proxy.scrollTo(parent, anchor: .top) }
                }
                .onChange(of: gridParent) { _, parent in
                    if let parent { proxy.scrollTo(parent, anchor: .top) }
                }
                .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow, .home, .end, .pageUp, .pageDown]) { press in
                    guard press.modifiers.isDisjoint(with: [.command, .option, .control]) else { return .ignored }
                    let columns = max(1, Int((geometry.size.width - 18) / 110))
                    let page = columns * max(1, Int(geometry.size.height / 122))
                    let shift = press.modifiers.contains(.shift)
                    switch press.key {
                    case .leftArrow: moveGrid(-1, mark: shift)
                    case .rightArrow: moveGrid(1, mark: shift)
                    case .upArrow: moveGrid(-columns, mark: shift)
                    case .downArrow: moveGrid(columns, mark: shift)
                    case .home: moveGrid(-tab.visibleEntries.count - 1, mark: shift, toEdge: true)
                    case .end: moveGrid(tab.visibleEntries.count + 1, mark: shift, toEdge: true)
                    case .pageUp: moveGrid(-page)
                    default: moveGrid(page)
                    }
                    return .handled
                }
                .onKeyPress("a", phases: .down) { key in
                    guard key.modifiers.contains(.command) else { return .ignored }
                    model.markAll()
                    return .handled
                }
            }
        }
    }

    private func parentTile(_ parent: URL) -> some View {
        let selected = tab.parentSelected
        let open = {
            navigate(parent)
            filesFocused = true
        }
        let select = {
            activate()
            filesFocused = true
            tab.selection = []
            selectGridParent()
        }
        return tileLabel("..", cursor: selected, marked: false) {
            Image(systemName: "arrow.up.circle.fill")
                .font(.system(size: 32))
                .foregroundStyle(CommanderStyle.green)
        }
        .onTapGesture(count: 2, perform: open)
        .onTapGesture(perform: select)
        .id(parent)
        .help("Nadřazená složka · dvojklik nebo Enter")
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Nadřazená složka")
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : [.isButton])
        .accessibilityAction { select() }
        .accessibilityAction(named: "Otevřít") { open() }
    }

    private func fileTile(_ item: FileEntry) -> some View {
        let marked = tab.selection.contains(item.url)
        let cursor = !tab.parentSelected && tab.cursorURL == item.url
        let tile = tileLabel(item.name, cursor: cursor, marked: marked) { FileThumbnail(item: item) }
            .onTapGesture(count: 2) { activate(); model.open(item, in: tab) }
            .onTapGesture { activate(); filesFocused = true; selectGrid(item.url) }
            .highPriorityGesture(TapGesture().modifiers(.command).onEnded {
                activate(); filesFocused = true; selectGrid(item.url, modifiers: .command)
            })
            .highPriorityGesture(TapGesture().modifiers(.shift).onEnded {
                activate(); filesFocused = true; selectGrid(item.url, modifiers: .shift)
            })
            .contextMenu { contextActions(marked ? tab.selection : [item.url], cursor: item.url) }
            .id(item.url)
            .accessibilityElement(children: .combine)
            .accessibilityLabel((item.availability == .local ? item.name : "\(item.name) · \(item.availability.rawValue)") + (marked ? ", označeno" : ""))
            .accessibilityAddTraits(marked || cursor ? [.isButton, .isSelected] : [.isButton])
            .accessibilityAction { activate(); filesFocused = true; selectGrid(item.url) }
            .accessibilityAction(named: "Přidat nebo odebrat z výběru") { activate(); selectGrid(item.url, modifiers: .command) }
            .accessibilityAction(named: "Otevřít") { activate(); model.open(item, in: tab) }
        return DraggableFileTile(url: item.url, folder: item.isDirectory && !item.isSymbolicLink, model: model) { tile }
    }

    private func tileLabel<Icon: View>(_ title: String, cursor: Bool, marked: Bool, @ViewBuilder icon: () -> Icon) -> some View {
        VStack(spacing: 6) {
            icon().frame(width: 76, height: 56).accessibilityHidden(true)
            Text(title).font(.system(size: 12)).lineLimit(2).multilineTextAlignment(.center).frame(height: 32)
                .foregroundStyle(marked ? Color.red : Color.primary)
        }
        .frame(maxWidth: .infinity).padding(8)
        .background(cursor ? Color.accentColor.opacity(0.10) : .clear, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(cursor ? Color.accentColor : .clear, lineWidth: 2))
        .contentShape(Rectangle())
    }

    @ViewBuilder private func contextActions(_ urls: Set<URL>, cursor: URL) -> some View {
        if !urls.isEmpty {
            Button("Otevřít") { prepare(cursor); model.openSelected() }
            if tab.entries.first(where: { $0.url == cursor })?.isDirectory == true {
                Button("Otevřít v novém tabu") { prepare(cursor); model.openSelectedFolder(inNewTab: true) }
                Button("Otevřít ve druhém panelu") { prepare(cursor); model.openSelectedFolder(inNewTab: false) }
            }
            Button("Spočítat velikost…") { activate(); model.calculateSize(Array(urls)) }.disabled(model.busy)
            Button("Kontrolní součty…") { prepare(cursor); model.calculateChecksum() }
                .disabled(model.busy || tab.remote != nil || !tab.entries.filter { urls.contains($0.url) }.allSatisfy { !$0.isDirectory && !$0.isSymbolicLink })
            Button(model.preferences.menuLabel("Náhled", for: .preview)) { prepare(cursor); model.preview() }
            Button(model.preferences.menuLabel("Upravit", for: .edit)) { prepare(cursor); model.edit() }
            Divider()
            Button(model.preferences.menuLabel("Kopírovat…", for: .copy)) { prepare(cursor); model.transfer(.copy) }.disabled(!model.canTransferSelection)
            Button(model.preferences.menuLabel("Přesunout…", for: .move)) { prepare(cursor); model.transfer(.move) }.disabled(!model.canTransferSelection)
            Button("Přejmenovat…") { prepare(cursor); model.rename() }.disabled(model.busy || tab.remote?.isReadOnly == true)
            Button("Hromadně přejmenovat…") { prepare(cursor); model.showBatchRename() }.disabled(model.busy || tab.remote != nil)
            Button(tab.remote == nil ? model.preferences.menuLabel("Do Koše…", for: .trash) : model.preferences.menuLabel("Smazat ze serveru…", for: .trash)) { prepare(cursor); model.trash() }.disabled(model.busy || tab.remote?.isReadOnly == true)
            Divider()
            Button("Kopírovat cesty") { prepare(cursor); model.copyPaths() }
            Button("Ukázat ve Finderu") { NSWorkspace.shared.activateFileViewerSelecting(Array(urls)) }.disabled(tab.remote != nil)
        }
        Button(model.preferences.menuLabel("Nová složka…", for: .folder)) { activate(); model.newItem(directory: true) }.disabled(model.busy)
        Button("Nový soubor…") { activate(); model.newItem(directory: false) }.disabled(model.busy)
        Button("Vybrat vše") { activate(); model.markAll() }
        Button("Invertovat výběr") { activate(); model.invertSelection() }
    }

    private func activate() { model.activeLeft = isLeft }
    private func navigate(_ url: URL) { activate(); tab.navigate(url, showHidden: model.preferences.showHidden) }
    private func prepare(_ cursor: URL) {
        activate()
        if !tab.selection.contains(cursor) { tab.selection = [] }
        tab.moveCursor(to: cursor)
    }

    private func selectGrid(_ url: URL, modifiers: NSEvent.ModifierFlags = []) {
        tab.endNameSearch()
        if modifiers.contains(.command) {
            tab.flipMarks([url])
        } else if modifiers.contains(.shift), let anchor = gridAnchor ?? tab.cursorURL,
                  let from = tab.visibleEntries.firstIndex(where: { $0.url == anchor }), let to = tab.visibleEntries.firstIndex(where: { $0.url == url }) {
            tab.selection = Set(tab.visibleEntries[min(from, to)...max(from, to)].map(\.url))
        } else { tab.selection = [] }
        tab.moveCursor(to: url)
        if !modifiers.contains(.shift) { gridAnchor = url }
    }

    private func selectGridParent() {
        tab.endNameSearch()
        tab.moveCursor(to: nil)
        gridAnchor = nil
    }

    private func moveGrid(_ offset: Int, mark: Bool = false, toEdge: Bool = false) {
        let listing = tab.listing
        let firstFile = gridParent == nil ? 0 : 1
        let count = firstFile + listing.entries.count
        guard count > 0 else { return }
        let current = tab.parentSelected && firstFile == 1
            ? 0
            : tab.cursorURL.flatMap { listing.indexByURL[$0] }.map { $0 + firstFile }
        let next = current.map { max(0, min(count - 1, $0 + offset)) } ?? 0
        if mark, let current {
            // The item left behind is marked; Home and End include the edge item.
            let step = next < current ? -1 : 1
            let end = toEdge ? next + step : (next == current ? current + step : next)
            tab.flipMarks(stride(from: current, to: end, by: step).filter { $0 >= firstFile }.map { listing.entries[$0 - firstFile].url })
        }
        if next < firstFile {
            selectGridParent()
        } else {
            tab.endNameSearch()
            tab.moveCursor(to: listing.entries[next - firstFile].url)
            gridAnchor = nil
        }
        activate()
    }
}

struct FileIcon: View {
    let item: FileEntry
    let size: CGFloat
    var body: some View {
        Group {
            if item.isDirectory {
                Image(systemName: "folder.fill").resizable().scaledToFit().foregroundStyle(CommanderStyle.folder)
            } else if item.availability != .local {
                Image(systemName: "icloud.and.arrow.down").resizable().scaledToFit().foregroundStyle(CommanderStyle.blue)
                    .accessibilityLabel(item.availability.rawValue)
            } else {
                Image(nsImage: FileIcons.image(for: item)).resizable().interpolation(.high).scaledToFit()
            }
        }.frame(width: size, height: size)
    }
}

@MainActor enum FileIcons {
    static let folder = NSImage(systemSymbolName: "folder.fill", accessibilityDescription: "Složka")
    private static let cache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 1024
        return cache
    }()

    static func image(for item: FileEntry) -> NSImage {
        let key = (item.url.isFileURL
            ? "\(item.url.absoluteString)|\(item.modified.timeIntervalSinceReferenceDate)|\(item.size)"
            : "type:\(item.fileExtension)") as NSString
        if let image = cache.object(forKey: key) { return image }
        let image = item.url.isFileURL ? NSWorkspace.shared.icon(forFile: item.url.path)
            : NSWorkspace.shared.icon(for: UTType(filenameExtension: item.fileExtension) ?? .data)
        cache.setObject(image, forKey: key)
        return image
    }
}
