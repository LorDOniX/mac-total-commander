import SwiftUI

struct FavoritesMenuContents: View {
    @Bindable var model: CommanderModel
    var folder: FolderTab? = nil
    var isLeft: Bool? = nil
    private var currentFolder: FolderTab { folder ?? model.tab }

    var body: some View {
        Button(model.preferences.favoritePaths.contains(currentFolder.directory.path) ? "Odebrat tuto složku z oblíbených" : "Přidat tuto složku do oblíbených") {
            if let isLeft { model.activeLeft = isLeft }
            model.toggleFavorite(currentFolder.directory)
        }
        Divider()
        FavoriteLocationsList(model: model, folder: folder, isLeft: isLeft)
    }
}

struct FavoriteLocationsList: View {
    @Bindable var model: CommanderModel
    var folder: FolderTab? = nil
    var isLeft: Bool? = nil

    var body: some View {
        if model.preferences.favoritePaths.isEmpty {
            Text("Žádné oblíbené složky")
        } else {
            ForEach(model.preferences.favoritePaths, id: \.self) { path in
                Button((path as NSString).abbreviatingWithTildeInPath) {
                    if let isLeft { model.activeLeft = isLeft }
                    model.openFavorite(path, in: folder)
                }.help(path)
            }
            Divider()
            Menu("Odebrat oblíbenou složku") {
                ForEach(model.preferences.favoritePaths, id: \.self) { path in
                    Button((path as NSString).abbreviatingWithTildeInPath) { model.preferences.favoritePaths.removeAll { $0 == path } }
                }
            }
        }
    }
}
