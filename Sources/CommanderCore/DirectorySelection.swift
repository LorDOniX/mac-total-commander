import Foundation

/// Reconcile by URL, so inserting or sorting rows never changes which files are marked.
/// The cursor is independent of the marks and moves to a neighbour when its file disappears.
public struct DirectorySelection: Sendable {
    public let selected: Set<URL>
    public let cursor: URL?
    public let parentSelected: Bool

    public init(selected: Set<URL>, cursor: URL?, parentSelected: Bool, previousURLs: [URL] = [],
                visibleURLs: [URL], hasParent: Bool) {
        let available = Set(visibleURLs)
        var next: URL?
        if let cursor, !(parentSelected && hasParent) {
            if available.contains(cursor) { next = cursor }
            else if let index = previousURLs.firstIndex(of: cursor) {
                next = previousURLs[index...].first(where: available.contains) ?? previousURLs[..<index].last(where: available.contains)
            }
        }
        self.selected = selected.intersection(available)
        self.parentSelected = next == nil && hasParent
        self.cursor = next ?? (hasParent ? nil : visibleURLs.first)
    }
}
