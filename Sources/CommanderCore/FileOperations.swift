import Foundation

public enum TransferKind: Sendable { case copy, move }

public struct OperationReport: Sendable {
    public var completed: [URL] = []
    public var failures: [String] = []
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
        var report = OperationReport()
        for source in sources {
            do {
                let target = directory.appendingPathComponent(source.lastPathComponent)
                let resolvedSource = source.resolvingSymlinksInPath().standardizedFileURL.path
                let resolvedTarget = target.resolvingSymlinksInPath().standardizedFileURL.path
                guard resolvedSource != resolvedTarget, !resolvedTarget.hasPrefix(resolvedSource + "/") else {
                    throw CommanderError.message("Nelze kopírovat ani přesouvat položku do sebe nebo její podsložky.")
                }
                try requireAvailable(target)
                switch kind {
                case .copy: try fm.copyItem(at: source, to: target)
                case .move: try fm.moveItem(at: source, to: target)
                }
                report.completed.append(source)
            } catch { report.failures.append("\(source.lastPathComponent): \(error.localizedDescription)") }
        }
        return report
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

    public static func zip(_ sources: [URL], to target: URL) throws {
        guard let parent = sources.first?.deletingLastPathComponent(), !sources.isEmpty else {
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
        // Build beside the final path, then publish with moveItem (which refuses collisions).
        let staging = target.deletingLastPathComponent().appendingPathComponent(".commander-\(UUID().uuidString).zip")
        defer { try? fm.removeItem(at: staging) }
        _ = try run("/usr/bin/zip", arguments: ["-q", "-r", "-y", staging.path] + sources.map { "./" + $0.lastPathComponent }, in: parent)
        try fm.moveItem(at: staging, to: target)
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
        try requireAvailable(target)
        // Work from an immutable private copy so validation and extraction use the same bytes.
        let staging = target.deletingLastPathComponent().appendingPathComponent(".commander-\(UUID().uuidString)")
        try fm.createDirectory(at: staging, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: staging) }
        let snapshot = staging.appendingPathComponent("source.zip")
        try fm.copyItem(at: archive, to: snapshot)
        let listing = try run("/usr/bin/zipinfo", arguments: ["-1", snapshot.path])
        try validateArchivePaths(listing)
        let details = try run("/usr/bin/zipinfo", arguments: ["-l", snapshot.path])
        guard !details.split(separator: "\n").contains(where: { $0.hasPrefix("l") }) else {
            throw CommanderError.message("Rozbalování archivů se symbolickými odkazy zatím není podporováno.")
        }
        let output = staging.appendingPathComponent("content")
        try fm.createDirectory(at: output, withIntermediateDirectories: false)
        _ = try run("/usr/bin/ditto", arguments: ["-x", "-k", snapshot.path, output.path])
        try fm.moveItem(at: output, to: target)
    }

    private static func run(_ executable: String, arguments: [String], in directory: URL? = nil) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.currentDirectoryURL = directory
        // Drain output before waitUntilExit so a large archive listing cannot fill the pipe.
        let output = Pipe()
        process.standardOutput = output
        // Keep stderr separate: valid filenames must not be mixed with diagnostics.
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
        // macOS zipinfo can sanitize individual UTF-8 bytes as control characters.
        // Only ASCII separators, traversal components and entry types are inspected;
        // ditto reads the actual names directly from the archive, never from this text.
        return String(decoding: data, as: UTF8.self)
    }
}
