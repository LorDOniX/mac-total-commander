import Foundation

/// Cheap validation for drag feedback. Filesystem identity and collisions are checked
/// again by the transfer engine when the copy actually starts.
public struct FileDropPlan: Sendable {
    public let sources: [URL]
    public let destination: URL

    public init(sources: [URL], destination: URL) throws {
        func validFileURL(_ url: URL) -> Bool {
            url.isFileURL && (url.host == nil || url.host == "" || url.host == "localhost") && !url.path.contains("\0")
        }
        guard validFileURL(destination) else { throw CommanderError.message("Cíl musí být složka v souborovém systému.") }
        guard !sources.isEmpty, sources.allSatisfy(validFileURL) else {
            throw CommanderError.message("Přetahování podporuje pouze soubory a složky, nikoli webové odkazy.")
        }
        let target = destination.standardizedFileURL
        var seen = Set<String>()
        var unique: [URL] = []
        for source in sources {
            let url = source.standardizedFileURL
            guard seen.insert(url.path).inserted else { continue }
            guard url.deletingLastPathComponent().path != target.path else {
                throw CommanderError.message("Položky už jsou v této složce. Pro vytvoření další kopie použijte F5 nebo vložení ze schránky.")
            }
            guard target.path != url.path, !target.path.hasPrefix(url.path == "/" ? "/" : url.path + "/") else {
                throw CommanderError.message("Položku nelze přetáhnout do sebe nebo její podsložky.")
            }
            unique.append(url)
        }
        self.sources = unique
        self.destination = target
    }
}
