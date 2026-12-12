import Foundation

public struct FolderSyncPlan: Sendable {
    public enum Direction: String, CaseIterable, Sendable {
        case leftToRight = "Zleva doprava"
        case rightToLeft = "Zprava doleva"
        case both = "Obousměrně"
    }

    public enum Decision: String, CaseIterable, Sendable {
        case skip = "Přeskočit"
        case leftToRight = "Použít levou verzi →"
        case rightToLeft = "← Použít pravou verzi"
    }

    public struct Row: Identifiable, Sendable {
        public let id: Data
        public let path: String
        public let issue: String?
        public let conflict: Bool
        public let left: Step?
        public let right: Step?
        public var defaultDecision: Decision {
            if conflict { return .skip }
            if left != nil { return .leftToRight }
            if right != nil { return .rightToLeft }
            return .skip
        }
    }

    public struct Step: Sendable {
        public let source: URL
        public let target: URL
        public let parent: FolderMergePlan.Destination
        private let sourceVersion: TransferFileIdentity
        let targetVersion: TransferFileIdentity?

        init?(source: URL, target: URL, replacing: Bool) throws {
            guard let sourceVersion = TransferFileIdentity(source) else { throw RegularFile.changedError() }
            let targetVersion = TransferFileIdentity(target)
            if replacing {
                guard sourceVersion.isRegular, let targetVersion, targetVersion.isRegular,
                      !sourceVersion.refersToSameObject(as: targetVersion) else { return nil }
            } else if targetVersion != nil { return nil }
            self.source = source
            self.target = target
            self.sourceVersion = sourceVersion
            self.targetVersion = targetVersion
            self.parent = try FolderMergePlan.Destination(target.deletingLastPathComponent())
        }

        func check(source: URL, target: URL) throws {
            guard source.path == self.source.path, target.path == self.target.path,
                  TransferFileIdentity(source) == sourceVersion, TransferFileIdentity(target) == targetVersion else {
                throw CommanderError.message("Zdroj nebo cíl se po náhledu změnil. Připravte nový náhled.")
            }
        }
    }

    public let rows: [Row]

    public static func read(left: URL, right: URL, direction: Direction) throws -> Self {
        guard RegularFile.validURL(left), RegularFile.validURL(right) else {
            throw CommanderError.message("Synchronizace vyžaduje dvě místní složky.")
        }
        let left = left.resolvingSymlinksInPath()
        let right = right.resolvingSymlinksInPath()
        let a = try FolderMergePlan.Destination(left)
        let b = try FolderMergePlan.Destination(right)
        guard !a.contains(right), !b.contains(left) else { throw CommanderError.message("Synchronizované složky se překrývají.") }
        let comparison = try FolderComparison.read(left: left, right: right, showHidden: true, mode: .contents, includeSubfolders: true)
        try a.validate()
        try b.validate()
        let rows: [Row] = try comparison.rows.compactMap { row in
            try Task.checkCancellation()
            let conflict = row.left != nil && row.right != nil
            var forward: Step?
            var backward: Step?
            var issue: String?
            switch row.status {
            case .onlyLeft, .onlyRight, .differentContent:
                // Use the real path of the existing item for collision resolution. For copies into a missing slot,
                // lstat also catches case and normalization aliases on the destination volume.
                if direction != .rightToLeft, let item = row.left, row.status != .onlyRight {
                    if case .special = item.kind { issue = "Zvláštní typ položky" }
                    else { forward = try Step(source: item.url, target: row.right?.url ?? right.appendingPathComponent(row.relativePath), replacing: conflict) }
                }
                if direction != .leftToRight, let item = row.right, row.status != .onlyLeft {
                    if case .special = item.kind { issue = "Zvláštní typ položky" }
                    else { backward = try Step(source: item.url, target: row.left?.url ?? left.appendingPathComponent(row.relativePath), replacing: conflict) }
                }
                if forward == nil, backward == nil, issue == nil {
                    if (row.status == .onlyRight && direction == .leftToRight) || (row.status == .onlyLeft && direction == .rightToLeft) { return nil }
                    issue = "Cíl už existuje nebo má stejnou identitu"
                }
            case .differentLink, .differentType, .unchecked:
                issue = "Odlišný nebo nepodporovaný typ položky"
            case .readError:
                issue = row.readError ?? "Položku nelze přečíst"
            default:
                return nil
            }
            return Row(id: row.id, path: row.relativePath, issue: issue, conflict: conflict, left: forward, right: backward)
        }
        return Self(rows: rows)
    }

    public static func apply(_ steps: [Step], cancellation: TransferCancellation,
                             progress: @Sendable (Int, Int, String) -> Void) -> OperationReport {
        var report = OperationReport()
        for (index, step) in steps.enumerated() {
            if cancellation.isCancelled { report.cancelled = true; break }
            progress(index, steps.count, step.source.path)
            let result = FileOperations.transfer([step.source], to: step.parent.url, kind: .copy,
                                                 collision: .fail, cancellation: cancellation,
                                                 expectedDestination: step.parent, synchronization: step, beforeItem: { _, _ in })
            report.completed += result.completed
            report.skipped += result.skipped
            report.failures += result.failures.map { "\(step.target.path) · \($0)" }
            if result.cancelled { report.cancelled = true; break }
            if result.interrupted { break }
        }
        return report
    }
}
