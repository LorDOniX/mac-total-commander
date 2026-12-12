import CryptoKit
import Darwin
import Foundation

public enum FileParts {
    public static let manifestName = "parts.commander.json"
    private static let maximumParts = 100_000
    private static let blockSize = 1_048_576

    public struct Manifest: Codable, Sendable {
        let version: Int
        public let fileName: String
        public let byteCount: Int64
        public let parts: [Part]
    }

    public struct Part: Codable, Sendable {
        public let bytes: Int64
        public let sha256: String
    }

    public static func split(_ source: URL, to target: URL, partBytes: Int64,
                             progress: @Sendable (Int64, Int64) -> Void = { _, _ in }) throws {
        guard partBytes > 0 else { throw CommanderError.message("Velikost části musí být kladná.") }
        let (input, identity) = try RegularFile.open(source)
        defer { try? input.close() }
        let size = Int64(identity.st_size)
        guard size == 0 || (size - 1) / partBytes < maximumParts else {
            throw CommanderError.message("Zvolte větší části. Limit je \(maximumParts) částí.")
        }
        try staging(for: target) { stage in
            var parts: [Part] = []
            var processed: Int64 = 0
            while processed < size {
                try Task.checkCancellation()
                let expected = min(partBytes, size - processed)
                let part = stage.appendingPathComponent(partName(parts.count))
                let handle = try create(part)
                defer { try? handle.close() }
                parts.append(try stream(input, into: handle, expected: expected) { bytes in
                    processed += bytes
                    progress(processed, size)
                })
            }
            try RegularFile.checkUnchanged(source, descriptor: input.fileDescriptor, initial: identity)
            let manifest = Manifest(version: 1, fileName: source.lastPathComponent, byteCount: size, parts: parts)
            try JSONEncoder().encode(manifest).write(to: stage.appendingPathComponent(manifestName), options: .withoutOverwriting)
            try publish(stage, to: target)
        }
    }

    public static func readManifest(_ manifest: URL) throws -> Manifest {
        let (file, identity) = try RegularFile.open(manifest)
        defer { try? file.close() }
        guard identity.st_size <= 16_777_216, let data = try RegularFile.readToLimit(file, limit: 16_777_216) else {
            throw CommanderError.message("Seznam částí je příliš velký.")
        }
        try RegularFile.checkUnchanged(manifest, descriptor: file.fileDescriptor, initial: identity)
        let result = try JSONDecoder().decode(Manifest.self, from: data)
        try FileOperations.validateName(result.fileName)
        guard result.version == 1, result.byteCount >= 0, result.parts.count <= maximumParts else {
            throw CommanderError.message("Neplatný seznam částí.")
        }
        var total: Int64 = 0
        for part in result.parts {
            guard part.bytes > 0, part.bytes <= result.byteCount - total,
                  part.sha256.utf8.count == 64, part.sha256.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else {
                throw CommanderError.message("Seznam částí obsahuje neplatnou velikost nebo kontrolní součet.")
            }
            total += part.bytes
        }
        guard total == result.byteCount else { throw CommanderError.message("Součet velikostí částí nesouhlasí.") }
        return result
    }

    public static func combine(_ manifest: URL, to target: URL,
                               progress: @Sendable (Int64, Int64) -> Void = { _, _ in }) throws {
        let recipe = try readManifest(manifest)
        try staging(for: target) { stage in
            let output = stage.appendingPathComponent("content")
            let handle = try create(output)
            defer { try? handle.close() }
            var processed: Int64 = 0
            for (index, part) in recipe.parts.enumerated() {
                try Task.checkCancellation()
                let url = manifest.deletingLastPathComponent().appendingPathComponent(partName(index))
                let (input, version) = try RegularFile.open(url)
                defer { try? input.close() }
                guard version.st_size == part.bytes else { throw CommanderError.message("Nesouhlasí velikost \(url.lastPathComponent).") }
                let measured = try stream(input, into: handle, expected: part.bytes) { bytes in
                    processed += bytes
                    progress(processed, recipe.byteCount)
                }
                try RegularFile.checkUnchanged(url, descriptor: input.fileDescriptor, initial: version)
                guard part.sha256 == measured.sha256 else { throw CommanderError.message("Nesouhlasí SHA-256 části \(url.lastPathComponent).") }
            }
            try handle.close()
            try publish(output, to: target)
        }
    }

    private static func partName(_ index: Int) -> String { String(format: "part-%06d", index + 1) }

    private static func stream(_ input: FileHandle, into output: FileHandle, expected: Int64, progress: (Int64) -> Void) throws -> Part {
        var sha = SHA256()
        var remaining = expected
        while remaining > 0 {
            try Task.checkCancellation()
            guard let block = try input.read(upToCount: Int(min(Int64(blockSize), remaining))), !block.isEmpty else {
                throw CommanderError.message("Při čtení částí chybí data.")
            }
            try output.write(contentsOf: block)
            sha.update(data: block)
            remaining -= Int64(block.count)
            progress(Int64(block.count))
        }
        return Part(bytes: expected, sha256: sha.finalize().map { String(format: "%02x", $0) }.joined())
    }

    private static func staging(for target: URL, _ work: (URL) throws -> Void) throws {
        guard RegularFile.validURL(target), !FileOperations.exists(target) else {
            throw CommanderError.message("Cíl už existuje nebo není místní.")
        }
        let fm = FileManager.default
        let stage = target.deletingLastPathComponent().appendingPathComponent(".commander-parts-" + UUID().uuidString)
        try fm.createDirectory(at: stage, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: stage) }
        try work(stage)
    }

    private static func create(_ url: URL) throws -> FileHandle {
        let descriptor = open(url.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
        guard descriptor >= 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
        return FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
    }

    private static func publish(_ source: URL, to target: URL) throws {
        try Task.checkCancellation()
        guard renamex_np(source.path, target.path, UInt32(RENAME_EXCL)) == 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }
    }
}
