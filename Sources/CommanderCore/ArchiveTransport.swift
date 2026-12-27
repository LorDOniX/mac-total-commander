import Darwin
import Foundation

/// Read-only contents of an opened archive. The listing stays in memory and is valid
/// only while the archive file itself has not changed.
struct ArchiveTransport: Sendable {
    let archive: URL
    let password: String?
    let maximumBytes: Int64?
    let hasEncryptedMembers: Bool
    private let contents: ArchiveFileSource
    private let version: TransferFileIdentity

    init(archive: URL, password: String?, maximumBytes: Int64?) throws {
        guard let version = TransferFileIdentity(archive) else { throw CommanderError.message("Archiv není dostupný.") }
        let members = try FileOperations.archiveMembers(archive, password: password)
        self.archive = archive
        self.password = password
        self.maximumBytes = maximumBytes
        self.version = version
        hasEncryptedMembers = members.contains(where: \.isEncrypted)
        contents = try ArchiveFileSource(members: members)
    }

    private init(_ other: Self, password: String) {
        archive = other.archive
        self.password = password
        maximumBytes = other.maximumBytes
        hasEncryptedMembers = other.hasEncryptedMembers
        contents = other.contents
        version = other.version
    }

    func unlocked(with password: String) throws -> Self {
        try validateArchivePassword(password)
        return Self(self, password: password)
    }

    func checkUnchanged() throws {
        guard TransferFileIdentity(archive) == version else {
            throw CommanderError.message("Archiv se změnil nebo není dostupný. Otevřete ho znovu.")
        }
    }
}

extension ArchiveTransport: RemoteTransport {
    var writable: Bool { false }

    func list(_ path: String) throws -> [RemoteItem] {
        try checkUnchanged()
        return try contents.entries(at: RemotePath.resolve(path)).map {
            RemoteItem($0.name, kind: $0.isDirectory ? .directory : .file, size: $0.size, modified: $0.modified)
        }
    }

    func download(_ path: String, to local: URL) throws {
        try checkUnchanged()
        let output = local.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: output) }
        try FileOperations.extractArchiveMember(String(RemotePath.resolve(path).dropFirst()), from: archive, to: output,
                                                password: password, maximumBytes: maximumBytes)
        guard Darwin.rename(output.path, local.path) == 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
    }

    func upload(_ local: URL, to path: String) throws { try rejectWrite() }
    func makeDirectory(_ path: String) throws { try rejectWrite() }
    func remove(_ path: String, directory: Bool) throws { try rejectWrite() }
    func rename(_ source: String, to target: String) throws { try rejectWrite() }

    private func rejectWrite() throws { throw CommanderError.message("Obsah archivu je jen ke čtení.") }
}
