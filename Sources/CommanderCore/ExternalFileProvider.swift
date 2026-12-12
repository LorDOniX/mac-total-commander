import Foundation

/// Version 1 of the external provider interface. The executor is supplied explicitly by the user.
public struct ExternalFileProvider: Sendable {
    public let name: String
    public let executable: URL

    public init(name: String, executable: URL) throws {
        guard RegularFile.validURL(executable), FileManager.default.isExecutableFile(atPath: executable.path) else {
            throw CommanderError.message("Vyberte spustitelný soubor poskytovatele.")
        }
        let label = name.trimmingCharacters(in: .whitespacesAndNewlines)
        self.name = label.isEmpty ? executable.lastPathComponent : label
        self.executable = executable
    }

    private struct Reply: Decodable {
        struct Entry: Decodable {
            let name: String
            let directory: Bool
            let bytes: Int64?
            let modified: TimeInterval?
        }
        let version: Int
        let entries: [Entry]
    }
}

extension ExternalFileProvider: RemoteTransport {
    var writable: Bool { false }

    func list(_ path: String) throws -> [RemoteItem] {
        let data = try RemoteProcess.run(executable.path, ["list", RemotePath.resolve(path)], maximumOutputBytes: 8_388_608)
        let result = try JSONDecoder().decode(Reply.self, from: data)
        guard result.version == 1, result.entries.count <= 100_000 else {
            throw CommanderError.message("Nepodporovaná verze nebo příliš velký výpis poskytovatele.")
        }
        var names = Set<String>()
        return try result.entries.map { entry in
            _ = try RemotePath.child("/", entry.name)
            let bytes = entry.directory ? 0 : (entry.bytes ?? -1)
            guard bytes >= 0, names.insert(entry.name).inserted else {
                throw CommanderError.message("Nejednoznačný název nebo chybějící velikost ve výpisu poskytovatele.")
            }
            return RemoteItem(entry.name, kind: entry.directory ? .directory : .file, size: bytes,
                              modified: entry.modified.map(Date.init(timeIntervalSince1970:)) ?? .distantPast)
        }
    }

    func download(_ path: String, to local: URL) throws {
        _ = try RemoteProcess.run(executable.path, ["download", RemotePath.resolve(path), local.path], maximumOutputBytes: 65_536)
        let (handle, version) = try RegularFile.open(local)
        defer { try? handle.close() }
        try RegularFile.checkUnchanged(local, descriptor: handle.fileDescriptor, initial: version)
    }

    func upload(_ local: URL, to path: String) throws { try rejectWrite() }
    func makeDirectory(_ path: String) throws { try rejectWrite() }
    func remove(_ path: String, directory: Bool) throws { try rejectWrite() }
    func rename(_ source: String, to target: String) throws { try rejectWrite() }

    private func rejectWrite() throws { throw CommanderError.message("Externí poskytovatel je určený ke čtení.") }
}
