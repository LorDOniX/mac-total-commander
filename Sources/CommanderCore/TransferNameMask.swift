import Foundation

/// New names for copied and moved items. The part before the last period and the extension are masked separately.
/// Plain characters overwrite the original ones, ? keeps one and * keeps the rest, so a*.* turns test.txt into aest.txt.
public enum TransferNameMask {
    public static func isMask(_ name: String) -> Bool { name.contains { "*?".contains($0) } }

    /// Splits typed text into an existing folder and an optional name or mask. A plain name needs a single item.
    public static func destination(_ text: String, relativeTo base: URL, names: [String]) throws -> (folder: URL, mask: String?) {
        do { return (try DirectoryReader.directory(at: text, relativeTo: base), nil) }
        catch {
            let path = text as NSString
            let mask = path.lastPathComponent
            guard !text.hasSuffix("/"), isMask(mask) || names.count == 1,
                  let folder = try? DirectoryReader.directory(at: path.deletingLastPathComponent, relativeTo: base) else { throw error }
            _ = try self.names(for: names, mask: mask)
            return (folder, mask)
        }
    }

    /// Rejects the whole batch when a name is invalid or two items would share one.
    static func names(for sources: [String], mask: String) throws -> [String] {
        var used = Set<String>()
        return try sources.map { source in
            let name = rename(source, mask: mask)
            try FileOperations.validateName(name)
            guard used.insert(name.precomposedStringWithCanonicalMapping.lowercased()).inserted else {
                throw CommanderError.message("Maska \(mask) dává více položkám stejný název: \(name)")
            }
            return name
        }
    }

    static func rename(_ name: String, mask: String) -> String {
        guard isMask(mask) else { return mask }
        let pattern = split(mask)
        guard let suffix = pattern.suffix else { return apply(mask, to: name) }
        let parts = split(name)
        let stem = apply(pattern.stem, to: parts.stem)
        // A name ending with a period keeps it.
        if parts.suffix == "", isMask(suffix) { return stem + "." }
        let result = apply(suffix, to: parts.suffix ?? "")
        return result.isEmpty ? stem : stem + "." + result
    }

    private static func split(_ name: String) -> (stem: String, suffix: String?) {
        guard let period = name.lastIndex(of: "."), period > name.startIndex else { return (name, nil) }
        return (String(name[..<period]), String(name[name.index(after: period)...]))
    }

    private static func apply(_ mask: String, to text: String) -> String {
        var rest = text[...]
        var result = ""
        for character in mask {
            switch character {
            case "*": result += rest; rest = ""
            case "?": if let next = rest.popFirst() { result.append(next) }
            default: result.append(character); _ = rest.popFirst()
            }
        }
        return result
    }
}
