import Darwin
import Foundation

/// A conditional inverse for a single local rename.
public struct RenameUndo: Sendable {
    public let original: URL
    public let renamed: URL
    private let identity: TransferFileIdentity
    private let parent: FolderMergePlan.Destination

    public static func rename(_ source: URL, to name: String) throws -> Self {
        try FileOperations.validateName(name)
        guard RegularFile.validURL(source), let version = TransferFileIdentity(source) else { throw RegularFile.changedError() }
        let parent = try FolderMergePlan.Destination(source.deletingLastPathComponent().resolvingSymlinksInPath())
        let current = parent.url.appendingPathComponent(source.lastPathComponent)
        let target = parent.url.appendingPathComponent(name)
        let step = Self(original: current, renamed: target, identity: version, parent: parent)
        try step.move(current, to: target)
        return step
    }

    public func revert() throws { try move(renamed, to: original) }

    private func move(_ source: URL, to destination: URL) throws {
        try parent.validate()
        guard TransferFileIdentity(source) == identity else { throw RegularFile.changedError() }
        guard renamex_np(source.path, destination.path, UInt32(RENAME_EXCL)) == 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }
    }
}
