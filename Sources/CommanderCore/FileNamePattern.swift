import Foundation

/// Filename masks use * and ?; semicolons separate alternatives. Other regex characters are escaped.
public struct FileNamePattern {
    private let regex: NSRegularExpression

    public init(_ pattern: String) throws {
        let masks = pattern.precomposedStringWithCanonicalMapping.split(separator: ";").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        guard !masks.isEmpty else { throw CommanderError.message("Zadejte masku, například *.txt nebo *.jpg;*.png.") }
        let alternatives = masks.map { mask in
            NSRegularExpression.escapedPattern(for: mask == "*.*" ? "*" : mask)
                .replacingOccurrences(of: "\\*", with: ".*")
                .replacingOccurrences(of: "\\?", with: ".")
        }.joined(separator: "|")
        regex = try NSRegularExpression(pattern: "\\A(?:\(alternatives))\\z", options: [.caseInsensitive, .dotMatchesLineSeparators])
    }

    public func matches(_ name: String) -> Bool {
        let normalized = name.precomposedStringWithCanonicalMapping
        return regex.firstMatch(in: normalized, range: NSRange(normalized.startIndex..<normalized.endIndex, in: normalized)) != nil
    }
}
