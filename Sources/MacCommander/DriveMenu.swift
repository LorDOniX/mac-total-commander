import AppKit
import SwiftUI

/// The list of places and disks opened from the keyboard, same as the mouse menu next to the path.
@MainActor extension CommanderModel {
    func showDriveMenu(left: Bool) {
        // Outside the main queue, so transfers keep reporting while the menu tracks.
        RunLoop.main.perform { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                guard let anchor = left ? self.leftDriveAnchor : self.rightDriveAnchor, anchor.window != nil else {
                    self.message = left ? "Levý panel není zobrazený." : "Pravý panel není zobrazený."
                    return
                }
                let volumes = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: nil, options: [.skipHiddenVolumes]) ?? []
                self.driveMenu(left: left, volumes: volumes).popUp(positioning: nil, at: .zero, in: anchor)
            }
        }
    }

    func driveMenu(left: Bool, volumes: [URL]) -> NSMenu {
        let menu = NSMenu()
        func place(_ title: String, _ path: String) -> NSMenuItem {
            DriveMenuItem(title: title) { [weak self] in self?.openPlace(path, left: left) }
        }
        if !preferences.favoritePaths.isEmpty {
            let favorites = NSMenu()
            for path in preferences.favoritePaths { favorites.addItem(place((path as NSString).abbreviatingWithTildeInPath, path)) }
            let item = NSMenuItem(title: "Oblíbené složky", action: nil, keyEquivalent: "")
            item.submenu = favorites
            menu.addItem(item)
            menu.addItem(.separator())
        }
        let home = FileManager.default.homeDirectoryForCurrentUser
        menu.addItem(place("Domů", home.path))
        for (title, folder) in [("Plocha", "Desktop"), ("Dokumenty", "Documents"), ("Stažené", "Downloads")] {
            menu.addItem(place(title, home.appendingPathComponent(folder).path))
        }
        menu.addItem(.separator())
        menu.addItem(place("Kořen disku /", "/"))
        for volume in volumes where volume.path != "/" { menu.addItem(place(volume.lastPathComponent, volume.path)) }
        return menu
    }

    private func openPlace(_ path: String, left: Bool) {
        activeLeft = left
        openFavorite(path)
        focusRequest += 1
    }
}

final class DriveMenuItem: NSMenuItem {
    private let run: () -> Void

    init(title: String, run: @escaping () -> Void) {
        self.run = run
        super.init(title: title, action: #selector(choose), keyEquivalent: "")
        target = self
    }
    @available(*, unavailable) required init(coder: NSCoder) { fatalError() }

    @objc private func choose() { run() }
}

/// Marks where the keyboard menu opens.
struct DriveMenuAnchor: NSViewRepresentable {
    let model: CommanderModel
    let isLeft: Bool

    func makeNSView(context: Context) -> NSView { NSView() }
    func updateNSView(_ view: NSView, context: Context) {
        if isLeft { model.leftDriveAnchor = view } else { model.rightDriveAnchor = view }
    }
}
