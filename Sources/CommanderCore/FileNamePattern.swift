import Foundation

/// Filename masks use * and ?; semicolons separate alternatives and exceptions follow a vertical bar.
/// Other regex characters are escaped.
public struct FileNamePattern {
    private let regex: NSRegularExpression
    private let exceptions: NSRegularExpression?

    public init(_ pattern: String) throws {
        let parts = pattern.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        let included = parts[0].trimmingCharacters(in: .whitespaces)
        regex = try Self.expression(parts.count > 1 && included.isEmpty ? "*" : included)
        exceptions = parts.count > 1 ? try Self.expression(parts[1]) : nil
    }

    private static func expression(_ pattern: String) throws -> NSRegularExpression {
        let masks = pattern.precomposedStringWithCanonicalMapping.split(separator: ";").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        guard !masks.isEmpty else { throw CommanderError.message("Zadejte masku, například *.txt nebo *.jpg;*.png.") }
        let alternatives = masks.map { mask in
            NSRegularExpression.escapedPattern(for: mask == "*.*" ? "*" : mask)
                .replacingOccurrences(of: "\\*", with: ".*")
                .replacingOccurrences(of: "\\?", with: ".")
        }.joined(separator: "|")
        return try NSRegularExpression(pattern: "\\A(?:\(alternatives))\\z", options: [.caseInsensitive, .dotMatchesLineSeparators])
    }

    public func matches(_ name: String) -> Bool {
        let normalized = name.precomposedStringWithCanonicalMapping
        let range = NSRange(normalized.startIndex..<normalized.endIndex, in: normalized)
        return regex.firstMatch(in: normalized, range: range) != nil && exceptions?.firstMatch(in: normalized, range: range) == nil
    }
}
