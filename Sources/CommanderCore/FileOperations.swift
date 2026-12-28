import Darwin
import Foundation

public enum TransferKind: String, Codable, Sendable { case copy, move }

public struct OperationReport: Sendable {
    public var completed: [URL] = []
    public var failures: [String] = []
    public var skipped: [URL] = []
    public var cancelled = false
    public internal(set) var interrupted = false
    public init() {}
}

public enum FileOperations {
    private static var fm: FileManager { FileManager() }

    public static func validateName(_ name: String) throws {
        guard !name.isEmpty, name != ".", name != "..", !name.contains("/"), !name.contains(":"), !name.contains("\0") else {
            throw CommanderError.message("Zadejte název bez lomítka, dvojtečky nebo nulového znaku.")
        }
    }

    // lexicallyExists also detects dangling symlinks, which must never be overwritten.
    public static func exists(_ url: URL) -> Bool {
        (try? fm.attributesOfItem(atPath: url.path)) != nil
    }

    private static func requireAvailable(_ url: URL) throws {
        guard !exists(url) else { throw CommanderError.message("Cíl již existuje: \(url.lastPathComponent). Nic nebylo přepsáno.") }
    }

    public static func createDirectory(named name: String, in directory: URL) throws {
        try validateName(name)
        let target = directory.appendingPathComponent(name)
        try requireAvailable(target)
        try fm.createDirectory(at: target, withIntermediateDirectories: false)
    }

    /// Slash nests folders and | separates several of them; every name is checked before anything is created.
    @discardableResult
    public static func createDirectories(_ input: String, in directory: URL) throws -> [URL] {
        let targets = try input.split(separator: "|", omittingEmptySubsequences: false).map { path in
            let names = path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
            for name in names { try validateName(name) }
            return names.reduce(directory) { $0.appendingPathComponent($1) }
        }
        for target in targets { try requireAvailable(target) }
        for target in targets { try fm.createDirectory(at: target, withIntermediateDirectories: true) }
        return targets
    }

    public static func createFile(named name: String, in directory: URL) throws {
        try validateName(name)
        let target = directory.appendingPathComponent(name)
        try requireAvailable(target)
        try Data().write(to: target, options: .withoutOverwriting)
    }

    public static func rename(_ source: URL, to name: String) throws {
        try validateName(name)
        let target = source.deletingLastPathComponent().appendingPathComponent(name)
        if source.lastPathComponent == name { return }
        try requireAvailable(target)
        try fm.moveItem(at: source, to: target)
    }

    public static func transfer(_ sources: [URL], to directory: URL, kind: TransferKind) -> OperationReport {
        transfer(sources, to: directory, kind: kind, collision: .fail)
    }

    public static func trash(_ sources: [URL]) -> OperationReport {
        var report = OperationReport()
        for source in sources {
            do {
                try fm.trashItem(at: source, resultingItemURL: nil)
                report.completed.append(source)
            } catch { report.failures.append("\(source.lastPathComponent): \(error.localizedDescription)") }
        }
        return report
    }

    /// Removes items past the Trash, a symbolic link without its target.
    public static func delete(_ sources: [URL]) -> OperationReport {
        delete(sources, volumes: FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: nil) ?? [])
    }

    static func delete(_ sources: [URL], volumes: [URL]) -> OperationReport {
        var report = OperationReport()
        let mounts = volumes.map { $0.resolvingSymlinksInPath().path }
        for source in sources {
            do {
                // Removing a mount point would erase the whole disk behind it.
                let path = source.deletingLastPathComponent().resolvingSymlinksInPath().appendingPathComponent(source.lastPathComponent).path
                guard !mounts.contains(where: { $0 == path || $0.hasPrefix(path + "/") }) else {
                    throw CommanderError.message("Je to připojený disk nebo ho obsahuje, trvale smazat nejde.")
                }
                try fm.removeItem(at: source)
                report.completed.append(source)
            } catch { report.failures.append("\(source.lastPathComponent): \(error.localizedDescription)") }
        }
        return report
    }

    public static func zip(_ sources: [URL], to target: URL) throws {
        try pack(sources, to: target, format: .zip)
    }

    public static func pack(_ sources: [URL], to target: URL, format: ArchiveFormat, password: String? = nil) throws {
        guard ArchiveFormat.writable.contains(format), target.isFileURL,
              sources.allSatisfy(\.isFileURL) else { throw CommanderError.message("Tento formát nebo umístění nelze použít k balení.") }
        guard password == nil || format == .zip else { throw CommanderError.message("Šifrovaný archiv lze vytvořit ve formátu ZIP.") }
        guard let parent = sources.first?.deletingLastPathComponent() else {
            throw CommanderError.message("Nejprve vyberte položky k zabalení.")
        }
        guard sources.allSatisfy({ $0.deletingLastPathComponent() == parent }) else {
            throw CommanderError.message("Položky musí být ve stejné složce.")
        }
        try requireAvailable(target)
        let resolvedTarget = target.resolvingSymlinksInPath().path
        for source in sources {
            let resolvedSource = source.resolvingSymlinksInPath().path
            guard resolvedTarget != resolvedSource, !resolvedTarget.hasPrefix(resolvedSource + "/") else {
                throw CommanderError.message("Archiv nemůže být uvnitř balené složky.")
            }
        }
        let staging = try createArchiveStaging(beside: target)
        defer { try? fm.removeItem(at: staging) }
        let output = staging.appendingPathComponent("content." + format.fileExtension)
        let names = sources.map { "./" + $0.lastPathComponent }
        if let password {
            try EncryptedZip.pack(sources, to: output, password: password)
        } else if format == .zip {
            _ = try run("/usr/bin/zip", arguments: ["-q", "-r", "-y", output.path] + names, in: parent)
        } else {
            _ = try run("/usr/bin/tar", arguments: ["-c", "--no-mac-metadata"] + format.tarOptions + ["-f", output.path] + names, in: parent)
        }
        try publishArchive(output, to: target)
    }

    public static func validateArchivePaths(_ listing: String) throws {
        for path in listing.split(separator: "\n", omittingEmptySubsequences: true) {
            let value = String(path)
            guard !value.hasPrefix("/"), !value.hasPrefix("\\"), !value.contains("\\"), !value.contains(":"),
                  !value.split(separator: "/").contains("..") else {
                throw CommanderError.message("Archiv obsahuje nebezpečnou cestu: \(value)")
            }
        }
    }

    public static func unzip(_ archive: URL, to target: URL) throws {
        try unpack(archive, to: target)
    }

    public static func unpack(_ archive: URL, to target: URL, password: String? = nil, maximumBytes: Int64? = nil) throws {
        guard archive.isFileURL, target.isFileURL else { throw CommanderError.message("Archiv i cíl musí být místní.") }
        try requireAvailable(target)
        let staging = try createArchiveStaging(beside: target)
        defer { try? fm.removeItem(at: staging) }
        let output = staging.appendingPathComponent("content")
        try fm.createDirectory(at: output, withIntermediateDirectories: false)
        try ArchiveExtractor.extract(archive, to: output, password: password, maximumBytes: maximumBytes)
        try publishArchive(output, to: target)
    }

    public static func archiveMembers(_ archive: URL, password: String? = nil) throws -> [ArchiveMember] {
        var members: [ArchiveMember] = []
        try ArchiveExtractor.scan(archive, password: password) { member, _, _ in
            guard members.count < 100_000 else { throw CommanderError.message("Náhled archivu podporuje nejvýše 100 000 položek.") }
            members.append(member)
            return true
        }
        return members
    }

    public static func extractArchiveMember(_ member: String, from archive: URL, to target: URL,
                                            password: String? = nil, maximumBytes: Int64? = nil) throws {
        guard target.isFileURL else { throw CommanderError.message("Cíl musí být místní.") }
        try requireAvailable(target)
        let staging = try createArchiveStaging(beside: target)
        defer { try? fm.removeItem(at: staging) }
        let output = staging.appendingPathComponent("content")
        var found = false
        let limit = ArchiveExtractor.outputLimit(in: staging, maximumBytes: maximumBytes)
        try ArchiveExtractor.scan(archive, password: password) { entry, pointer, reader in
            if entry.path == member, !entry.isDirectory {
                _ = try ArchiveExtractor.read(entry, entry: pointer, reader: reader, to: output, limit: limit)
                found = true
            }
            // Validate the rest of the archive too, including ambiguous duplicate names.
            return true
        }
        guard found else { throw CommanderError.message("Soubor se v archivu nenašel.") }
        try publishArchive(output, to: target)
    }

    /// Extracts the chosen files and folders in one pass over the archive. Nothing is published until all of it is read.
    static func extractArchiveMembers(_ paths: [String], from archive: URL, to directory: URL, collision: TransferCollision,
                                      password: String?, maximumBytes: Int64?, identify: (String) -> URL) throws -> OperationReport {
        var report = OperationReport()
        var roots: [(path: String, name: String, output: String)] = []
        for path in paths {
            let member = path.split(separator: "/").joined(separator: "/")
            let name = (member as NSString).lastPathComponent
            try validateName(name)
            if exists(directory.appendingPathComponent(name)) {
                if collision == .fail { throw CommanderError.message("Cíl už existuje: \(name)") }
                if collision != .keepBoth { report.skipped.append(identify(path)); continue }
            }
            roots.append((path, name, String(roots.count)))
        }
        guard !roots.isEmpty else { return report }
        let staging = try createArchiveStaging(beside: directory.appendingPathComponent("archive"))
        defer { try? fm.removeItem(at: staging) }
        let outputs = Dictionary(roots.map { ($0.path.split(separator: "/").joined(separator: "/"), $0.output) }, uniquingKeysWith: { first, _ in first })
        var directories: [(URL, Date)] = []
        var written: Int64 = 0
        let limit = ArchiveExtractor.outputLimit(in: staging, maximumBytes: maximumBytes)
        try ArchiveExtractor.scan(archive, password: password) { entry, pointer, reader in
            let parts = entry.path.split(separator: "/")
            for depth in 1...parts.count {
                guard let output = outputs[parts.prefix(depth).joined(separator: "/")] else { continue }
                let target = parts.dropFirst(depth).reduce(staging.appendingPathComponent(output)) { $0.appendingPathComponent(String($1)) }
                if entry.isDirectory {
                    try fm.createDirectory(at: target, withIntermediateDirectories: true)
                    if let modified = entry.modified { directories.append((target, modified)) }
                } else {
                    try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                    written += try ArchiveExtractor.read(entry, entry: pointer, reader: reader, to: target, limit: limit - written)
                }
                break
            }
            return true
        }
        for (url, date) in directories { try fm.setAttributes([.modificationDate: date], ofItemAtPath: url.path) }
        for root in roots {
            let output = staging.appendingPathComponent(root.output)
            guard let attributes = try? fm.attributesOfItem(atPath: output.path) else {
                report.failures.append("\(root.name): Položka se v archivu nenašla.")
                continue
            }
            let suffix = attributes[.type] as? FileAttributeType == .typeDirectory ? "" : (root.name as NSString).pathExtension
            let stem = suffix.isEmpty ? root.name : (root.name as NSString).deletingPathExtension
            var name = root.name
            var number = 2
            while true {
                if renamex_np(output.path, directory.appendingPathComponent(name).path, UInt32(RENAME_EXCL)) == 0 {
                    report.completed.append(identify(root.path))
                    break
                }
                let code = errno
                if code == EEXIST, collision == .keepBoth {
                    name = "\(stem) (\(number))" + (suffix.isEmpty ? "" : ".\(suffix)")
                    number += 1
                    continue
                }
                if code == EEXIST, collision != .fail { report.skipped.append(identify(root.path)) }
                else { report.failures.append("\(root.name): \(NSError(domain: NSPOSIXErrorDomain, code: Int(code)).localizedDescription)") }
                break
            }
        }
        return report
    }

    private static func createArchiveStaging(beside target: URL) throws -> URL {
        let staging = target.deletingLastPathComponent().appendingPathComponent(".commander-archive-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: staging, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        return staging
    }

    private static func publishArchive(_ source: URL, to target: URL) throws {
        guard renamex_np(source.path, target.path, UInt32(RENAME_EXCL)) == 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }
    }

    private static func run(_ executable: String, arguments: [String], in directory: URL? = nil) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.currentDirectoryURL = directory
        // Drain output before waitUntilExit so a large archive listing cannot fill the pipe.
        let output = Pipe()
        process.standardOutput = output
        // Keep stderr separate from command output.
        let errorURL = fm.temporaryDirectory.appendingPathComponent("commander-\(UUID().uuidString).log")
        guard fm.createFile(atPath: errorURL.path, contents: nil) else { throw CommanderError.message("Nelze vytvořit dočasný log.") }
        defer { try? fm.removeItem(at: errorURL) }
        let errorHandle = try FileHandle(forWritingTo: errorURL)
        defer { try? errorHandle.close() }
        process.standardError = errorHandle
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            let details = (try? String(contentsOf: errorURL, encoding: .utf8)) ?? ""
            throw CommanderError.message("Operace archivu selhala (\(process.terminationStatus)). \(details)")
        }
        return String(decoding: data, as: UTF8.self)
    }
}
