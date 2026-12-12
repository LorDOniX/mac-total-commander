import AppKit
import CommanderCore
import Foundation

/// Main-actor coordinator: coalesces events, pauses listings during operations/dialogs,
/// and retries unavailable folders without starting overlapping reads.
@MainActor
final class FolderObservation {
    private weak var model: CommanderModel?
    private var monitor: DirectoryMonitor?
    private var setup: Task<Void, Never>?
    private var drainTask: Task<Void, Never>?
    private var retryTask: Task<Void, Never>?
    private var generation = UUID()
    private var directories: Set<URL> = []
    private var recursiveDirectories: Set<URL> = []
    private var pending: Set<URL> = []
    private var fallback: Set<URL> = []
    private var monitorFailed = false

    init(model: CommanderModel) { self.model = model }

    func watch(_ locations: [URL], recursive: [URL]) {
        let next = Set(locations.map(DirectoryMonitor.directoryURL))
        let nextRecursive = Set(recursive.map(DirectoryMonitor.directoryURL))
        guard next != directories || nextRecursive != recursiveDirectories || retryTask == nil else { return }
        directories = next
        recursiveDirectories = nextRecursive
        pending.formIntersection(next)
        configure()
        if retryTask == nil {
            retryTask = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(8))
                    guard !Task.isCancelled, let self else { return }
                    self.retryUnavailableFolders()
                }
            }
        }
    }

    func stop() {
        generation = UUID()
        setup?.cancel(); setup = nil
        drainTask?.cancel(); drainTask = nil
        retryTask?.cancel(); retryTask = nil
        monitor?.cancel(); monitor = nil
        pending = []
        directories = []
        recursiveDirectories = []
    }

    private func configure() {
        generation = UUID()
        let token = generation
        let locations = Array(directories)
        let recursive = recursiveDirectories
        monitor?.cancel(); monitor = nil
        setup?.cancel()
        // A slow/unavailable volume must not start another stream setup on every retry tick.
        monitorFailed = false
        fallback = directories
        guard !locations.isEmpty else { return }
        let receive: @Sendable (DirectoryChange) -> Void = { [weak self] change in
            Task { @MainActor [weak self] in
                guard let self, self.generation == token else { return }
                self.pending.formUnion(change.directories.intersection(self.directories))
                self.scheduleDrain()
                if change.requiresRestart { self.configure() }
            }
        }
        setup = Task { [weak self] in
            let result = await Task.detached(priority: .utility) {
                Result { try DirectoryMonitor(directories: locations, recursiveDirectories: recursive, handler: receive) }
            }.value
            guard let self, self.generation == token else {
                if case .success(let unused) = result { unused.cancel() }
                return
            }
            self.setup = nil
            switch result {
            case .success(let monitor):
                self.monitor = monitor
                self.fallback = monitor.fallbackDirectories
                self.monitorFailed = false
            case .failure:
                self.monitorFailed = true
                self.fallback = self.directories
            }
            // Covers changes between the initial listing and stream startup.
            self.pending.formUnion(self.directories)
            self.scheduleDrain()
        }
    }

    private func scheduleDrain() {
        guard drainTask == nil else { return }
        drainTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(300))
                guard !Task.isCancelled, let self, let model = self.model else { return }
                if model.busy || NSApp.modalWindow != nil || NSEvent.pressedMouseButtons != 0 { continue }
                let changed = self.pending.intersection(self.directories)
                self.pending = []
                self.drainTask = nil
                for tab in model.visibleFolders where tab.remote == nil && changed.contains(DirectoryMonitor.directoryURL(tab.directory)) {
                    tab.refresh(showHidden: model.preferences.showHidden)
                }
                return
            }
        }
    }

    private func retryUnavailableFolders() {
        guard let model else { stop(); return }
        pending.formUnion(fallback)
        for tab in model.visibleFolders where tab.remote == nil && tab.error != nil { pending.insert(DirectoryMonitor.directoryURL(tab.directory)) }
        if monitorFailed { configure() }
        if !pending.isEmpty { scheduleDrain() }
    }
}

@MainActor
extension CommanderModel {
    var visibleFolders: [FolderTab] {
        singlePanel ? [tab] : [left.current, right.current]
    }
    var visibleFolderIDs: [UUID] { visibleFolders.map(\.id) }
    var observedDirectories: [URL] { visibleFolders.filter { $0.remote == nil }.map(\.directory) }
    var observedRecursiveDirectories: [URL] {
        visibleFolders.filter { $0.remote == nil && ($0.recursiveFiles || (preferences.showFolderSizes && !$0.iconView)) }.map(\.directory)
    }

    func observeFolders() {
        if folderObservation == nil { folderObservation = FolderObservation(model: self) }
        folderObservation?.watch(observedDirectories, recursive: observedRecursiveDirectories)
    }
    func stopObservingFolders() {
        folderObservation?.stop()
        folderObservation = nil
    }
}
