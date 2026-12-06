import Darwin
import Foundation

public struct BatchRenameOptions: Equatable, Sendable {
    public enum LetterCase: String, CaseIterable, Sendable {
        case unchanged, lower, upper, capitalized

        func apply(_ value: String) -> String {
            switch self {
            case .unchanged: value
            case .lower: value.lowercased()
            case .upper: value.uppercased()
            case .capitalized: value.capitalized
            }
        }
    }

    public var nameMask = "[N]"
    public var extensionMask = "[E]"
    public var find = ""
    public var replacement = ""
    public var regularExpression = false
    public var caseSensitive = false
    public var letterCase: LetterCase = .unchanged
    public var counterStart = 1
    public var counterStep = 1
    public var counterDigits = 1

    public init() {}
}

public struct BatchRenamePlan: Sendable {
    public struct Row: Identifiable, Sendable {
        public var id: URL { source }
        public let source: URL
        public let proposedName: String
        public fileprivate(set) var issue: String?
        fileprivate let identity: RenameIdentity?

        public var changes: Bool { !source.lastPathComponent.utf8.elementsEqual(proposedName.utf8) }
        public var target: URL { source.deletingLastPathComponent().appendingPathComponent(proposedName) }
    }

    public let rows: [Row]
    public var canApply: Bool { rows.contains(where: \.changes) && rows.allSatisfy { $0.issue == nil } }
}

public enum BatchRename {
    public static func preview(_ items: [FileEntry], options: BatchRenameOptions) throws -> BatchRenamePlan {
        guard (1...18).contains(options.counterDigits) else {
            throw CommanderError.message("Počet číslic čítače musí být od 1 do 18.")
        }
        let nameMask = try RenameMask(options.nameMask)
        let extensionMask = try RenameMask(options.extensionMask)
        let regex: NSRegularExpression?
        if options.regularExpression && !options.find.isEmpty {
            do {
                regex = try NSRegularExpression(pattern: options.find, options: options.caseSensitive ? [] : .caseInsensitive)
            } catch { throw CommanderError.message("Regulární výraz není platný.") }
        } else { regex = nil }

        let usesCounter = nameMask.usesCounter || extensionMask.usesCounter
        var rows: [BatchRenamePlan.Row] = []
        rows.reserveCapacity(items.count)
        for (index, item) in items.enumerated() {
            try Task.checkCancellation()
            let counter: String
            if usesCounter {
                let (offset, overflow) = index.multipliedReportingOverflow(by: options.counterStep)
                let (value, sumOverflow) = options.counterStart.addingReportingOverflow(offset)
                guard !overflow && !sumOverflow else { throw CommanderError.message("Čítač překročil rozsah celých čísel.") }
                let magnitude = String(value.magnitude)
                counter = (value < 0 ? "-" : "") + String(repeating: "0", count: max(0, options.counterDigits - magnitude.count)) + magnitude
            } else { counter = "" }
            let original = item.name
            let stem: String
            let suffix: String
            if !item.isDirectory, let dot = original.lastIndex(of: "."),
               dot != original.startIndex, original.index(after: dot) != original.endIndex {
                stem = String(original[..<dot])
                suffix = String(original[original.index(after: dot)...])
            } else {
                stem = original
                suffix = ""
            }
            let parent = item.url.deletingLastPathComponent().lastPathComponent
            let name = nameMask.expand(name: stem, ext: suffix, parent: parent, counter: counter)
            let ext = item.isDirectory ? "" : extensionMask.expand(name: stem, ext: suffix, parent: parent, counter: counter)
            var proposed = name + (ext.isEmpty ? "" : "." + ext)
            if let regex {
                proposed = regex.stringByReplacingMatches(in: proposed, range: NSRange(proposed.startIndex..., in: proposed),
                                                           withTemplate: options.replacement)
            } else if !options.find.isEmpty {
                proposed = proposed.replacingOccurrences(of: options.find, with: options.replacement,
                                                          options: options.caseSensitive ? [] : .caseInsensitive)
            }
            let identity = RenameIdentity(item.url)
            rows.append(.init(source: item.url, proposedName: options.letterCase.apply(proposed), issue: nil, identity: identity))
        }
        return BatchRenamePlan(rows: try validate(rows))
    }

    public static func apply(_ plan: BatchRenamePlan) throws -> OperationReport {
        let checked = BatchRenamePlan(rows: try validate(plan.rows))
        guard checked.canApply else {
            let issues = checked.rows.compactMap { row in row.issue.map { "\(row.source.path) · \($0)" } }
            throw CommanderError.message((["Dávku nelze přejmenovat."] + issues.prefix(12)).joined(separator: "\n"))
        }
        let fm = FileManager.default
        var workspaces: [URL: URL] = [:]
        var moved: [StagedRename] = []
        defer { for url in workspaces.values { _ = rmdir(url.path) } }

        do {
            for row in checked.rows where row.changes {
                let parent = row.source.deletingLastPathComponent()
                let workspace: URL
                if let existing = workspaces[parent] { workspace = existing }
                else {
                    workspace = parent.appendingPathComponent(".commander-rename-\(UUID().uuidString)", isDirectory: true)
                    try fm.createDirectory(at: workspace, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
                    workspaces[parent] = workspace
                }
                guard RenameIdentity(row.source) == row.identity else {
                    throw CommanderError.message("Zdroj se od náhledu změnil: \(row.source.path)")
                }
                let stagedURL = workspace.appendingPathComponent(row.source.lastPathComponent)
                try moveExclusively(row.source, to: stagedURL)
                moved.append(StagedRename(row: row, stagedURL: stagedURL))
                guard RenameIdentity(stagedURL) == row.identity else {
                    throw CommanderError.message("Zdroj se při přejmenování změnil: \(row.source.path)")
                }
            }
            for index in moved.indices {
                let item = moved[index]
                try moveExclusively(item.stagedURL, to: item.row.target)
                moved[index].published = true
            }
        } catch {
            var report = OperationReport()
            report.failures = [error.localizedDescription]
            // Withdraw published targets before restoring any originals, including cycles.
            for index in moved.indices.reversed() where moved[index].published {
                let item = moved[index]
                do {
                    guard RenameIdentity(item.row.target) == item.row.identity else {
                        throw CommanderError.message("Cíl se mezitím změnil: \(item.row.target.path)")
                    }
                    try moveExclusively(item.row.target, to: item.stagedURL)
                    moved[index].published = false
                } catch { report.failures.append("Vrácení položky \(item.row.target.path) selhalo. \(error.localizedDescription)") }
            }
            for item in moved where !item.published {
                do { try moveExclusively(item.stagedURL, to: item.row.source) }
                catch { report.failures.append("Položka zůstala v \(item.stagedURL.path). \(error.localizedDescription)") }
            }
            return report
        }
        var report = OperationReport()
        report.completed = moved.map(\.row.target)
        return report
    }

    private struct StagedRename {
        let row: BatchRenamePlan.Row
        let stagedURL: URL
        var published = false
    }

    private static func moveExclusively(_ source: URL, to target: URL) throws {
        guard renamex_np(source.path, target.path, UInt32(RENAME_EXCL)) == 0 else {
            let error = NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
            throw CommanderError.message("\(source.lastPathComponent) → \(target.path) · \(error.localizedDescription)")
        }
    }

    private static func validate(_ input: [BatchRenamePlan.Row]) throws -> [BatchRenamePlan.Row] {
        var rows = input
        var parents: [URL: RenameParent] = [:]
        var sourceKeys: [String] = []
        var targetKeys: [String] = []
        var sourceCounts: [String: Int] = [:]
        var targetCounts: [String: Int] = [:]
        var moving: [String: RenameIdentity] = [:]
        for row in rows {
            try Task.checkCancellation()
            let parent = row.source.deletingLastPathComponent()
            let location = parents[parent] ?? RenameParent(parent)
            parents[parent] = location
            let source = location.key(for: row.source.lastPathComponent)
            let target = location.key(for: row.proposedName)
            sourceKeys.append(source)
            targetKeys.append(target)
            sourceCounts[source, default: 0] += 1
            targetCounts[target, default: 0] += 1
            if row.changes { moving[source] = row.identity }
        }
        for index in rows.indices {
            try Task.checkCancellation()
            let row = rows[index]
            if row.identity == nil || RenameIdentity(row.source) != row.identity {
                rows[index].issue = "Zdroj už není dostupný nebo se změnil."
            } else if sourceCounts[sourceKeys[index], default: 0] > 1 {
                rows[index].issue = "Zdroj je v dávce vícekrát."
            } else if row.changes && ((try? FileOperations.validateName(row.proposedName)) == nil || row.proposedName.utf8.count > 255) {
                rows[index].issue = "Nový název je neplatný nebo příliš dlouhý."
            } else if targetCounts[targetKeys[index], default: 0] > 1 {
                rows[index].issue = "Stejný cílový název má více položek ve stejné složce."
            } else if row.changes, let occupied = RenameIdentity(row.target), moving[targetKeys[index]] != occupied {
                rows[index].issue = "Cílový název už používá jiná položka."
            } else {
                var parent = (sourceKeys[index] as NSString).deletingLastPathComponent
                while !parent.isEmpty && parent != "/" {
                    if moving[parent] != nil {
                        rows[index].issue = "Dávka zahrnuje i nadřazenou složku této položky."
                        break
                    }
                    parent = (parent as NSString).deletingLastPathComponent
                }
            }
        }
        return rows
    }
}

private struct RenameParent {
    let path: String
    let caseSensitive: Bool

    init(_ url: URL) {
        path = url.resolvingSymlinksInPath().standardizedFileURL.path
        caseSensitive = (try? url.resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey]).volumeSupportsCaseSensitiveNames) == true
    }

    func key(for name: String) -> String {
        let combined = (path == "/" ? "/" : path + "/") + name
        let folded = caseSensitive ? combined : combined.folding(options: [.caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
        return folded.precomposedStringWithCanonicalMapping
    }
}

private struct RenameIdentity: Equatable, Sendable {
    let device: dev_t
    let inode: ino_t
    let birthSeconds: Int
    let birthNanos: Int

    init?(_ url: URL) {
        var attributes = stat()
        guard lstat(url.path, &attributes) == 0 else { return nil }
        device = attributes.st_dev
        inode = attributes.st_ino
        birthSeconds = attributes.st_birthtimespec.tv_sec
        birthNanos = attributes.st_birthtimespec.tv_nsec
    }
}

private struct RenameMask {
    private enum Part {
        case literal(String), name(Int?, Int?), ext, parent, counter
    }
    private let parts: [Part]
    var usesCounter: Bool {
        parts.contains { part in
            if case .counter = part { return true }
            return false
        }
    }

    init(_ mask: String) throws {
        var parts: [Part] = []
        var rest = mask[...]
        while !rest.isEmpty {
            if rest.hasPrefix("[[]") { parts.append(.literal("[")); rest = rest.dropFirst(3); continue }
            if rest.hasPrefix("[]]") { parts.append(.literal("]")); rest = rest.dropFirst(3); continue }
            if rest.first != "[" {
                let literal = rest.prefix { $0 != "[" }
                parts.append(.literal(String(literal)))
                rest = rest.dropFirst(literal.count)
                continue
            }
            guard let end = rest.firstIndex(of: "]") else { throw CommanderError.message("V masce chybí uzavírací závorka ].") }
            let token = rest[rest.index(after: rest.startIndex)..<end].uppercased()
            switch token {
            case "N": parts.append(.name(nil, nil))
            case "E": parts.append(.ext)
            case "P": parts.append(.parent)
            case "C": parts.append(.counter)
            default:
                guard token.hasPrefix("N") else { throw CommanderError.message("Neznámá značka masky [\(token)].") }
                let bounds = token.dropFirst().split(separator: "-", omittingEmptySubsequences: false)
                let first = bounds.first.flatMap { Int($0) }
                let last = bounds.count == 2 ? Int(bounds[1]) : first
                guard (1...2).contains(bounds.count), first.map({ $0 > 0 }) ?? (bounds.count == 2 && bounds[0].isEmpty),
                      last.map({ $0 >= (first ?? 1) }) ?? (bounds.count == 2 && bounds[1].isEmpty && first != nil) else {
                    throw CommanderError.message("Neplatný rozsah v masce [\(token)].")
                }
                parts.append(.name(first, last))
            }
            rest = rest[rest.index(after: end)...]
        }
        self.parts = parts
    }

    func expand(name: String, ext: String, parent: String, counter: String) -> String {
        parts.map { part in
            switch part {
            case .literal(let text): return text
            case .name(let first, let last):
                let start = (first ?? 1) - 1
                if let last { return String(name.dropFirst(start).prefix(last - start)) }
                return String(name.dropFirst(start))
            case .ext: return ext
            case .parent: return parent
            case .counter: return counter
            }
        }.joined()
    }
}
