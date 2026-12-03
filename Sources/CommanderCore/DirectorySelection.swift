import Foundation

/// Reconcile by URL, so inserting or sorting rows never changes which files are marked.
public struct DirectorySelection: Sendable {
    public let selected: Set<URL>
    public let cursor: URL?
    public let parentSelected: Bool

    public init(selected: Set<URL>, cursor: URL?, parentSelected: Bool, visibleURLs: [URL], hasParent: Bool) {
        let available = Set(visibleURLs)
        var remaining = selected.intersection(available)
        var parent = parentSelected && hasParent && remaining.isEmpty
        if !selected.isEmpty && remaining.isEmpty {
            if hasParent { parent = true }
            else if let first = visibleURLs.first { remaining = [first] }
        }
        self.selected = remaining
        self.parentSelected = parent
        self.cursor = parent ? nil : (cursor.flatMap { available.contains($0) ? $0 : nil } ?? visibleURLs.first { remaining.contains($0) })
    }
}
