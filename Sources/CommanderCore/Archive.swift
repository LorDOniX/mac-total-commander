import CArchive
import Darwin
import Foundation

public enum ArchiveFormat: String, CaseIterable, Identifiable, Sendable {
    case zip, sevenZip, tar, gzipTar, bzipTar, xzTar, rar

    public var id: String { rawValue }
    public var fileExtension: String {
        switch self {
        case .zip: "zip"
        case .sevenZip: "7z"
        case .tar: "tar"
        case .gzipTar: "tar.gz"
        case .bzipTar: "tar.bz2"
        case .xzTar: "tar.xz"
        case .rar: "rar"
        }
    }

    public var title: String { fileExtension.uppercased() }
    public static let writable: [Self] = allCases.filter { $0 != .rar }

    public init?(fileName: String) {
        let lower = fileName.lowercased()
        let aliases: [(String, Self)] = [(".tgz", .gzipTar), (".tbz2", .bzipTar), (".tbz", .bzipTar), (".txz", .xzTar)]
        guard let format = Self.allCases.first(where: { lower.hasSuffix("." + $0.fileExtension) }) ??
                aliases.first(where: { lower.hasSuffix($0.0) })?.1 else { return nil }
        self = format
    }

    public static func baseName(of archive: String) -> String {
        guard let format = Self(fileName: archive) else { return archive }
        let suffix = "." + format.fileExtension
        if archive.lowercased().hasSuffix(suffix) { return String(archive.dropLast(suffix.count)) }
        return (archive as NSString).deletingPathExtension
    }

    var tarOptions: [String] {
        switch self {
        case .zip: ["--format", "zip"]
        case .sevenZip: ["--format", "7zip"]
        case .tar: ["--format", "pax"]
        case .gzipTar: ["--format", "pax", "-z"]
        case .bzipTar: ["--format", "pax", "-j"]
        case .xzTar: ["--format", "pax", "-J"]
        case .rar: []
        }
    }
}

public struct ArchiveMember: Identifiable, Sendable {
    public let path: String
    public let isDirectory: Bool
    public let size: Int64?
    public let modified: Date?
    public internal(set) var isEncrypted = false
    public var id: String { path }
}

enum ArchiveExtractor {
    static func scan(_ source: URL, password: String?, _ visit: (ArchiveMember, OpaquePointer, OpaquePointer) throws -> Bool) throws {
        let (input, identity) = try RegularFile.open(source)
        defer { try? input.close() }
        guard let reader = archive_read_new() else { throw CommanderError.message("Nelze načíst archiv.") }
        defer { _ = archive_read_free(reader) }

        for enable in [
            archive_read_support_filter_none, archive_read_support_filter_gzip, archive_read_support_filter_bzip2,
            archive_read_support_filter_xz, archive_read_support_format_zip, archive_read_support_format_tar,
            archive_read_support_format_7zip, archive_read_support_format_rar, archive_read_support_format_rar5
        ] {
            try archiveCheck(enable(reader), reader)
        }
        if let password {
            try validateArchivePassword(password)
            try archiveCheck(archive_read_add_passphrase(reader, password), reader)
        }
        try archiveCheck(archive_read_open_fd(reader, input.fileDescriptor, 65_536), reader)
        var filePaths = Set<String>()
        while true {
            try Task.checkCancellation()
            var entry: OpaquePointer?
            let status = archive_read_next_header(reader, &entry)
            if status == ARCHIVE_EOF { break }
            try archiveCheck(status, reader)
            guard let entry, let pathname = archive_entry_pathname_utf8(entry) ?? archive_entry_pathname(entry),
                  let path = String(validatingCString: pathname) else { throw CommanderError.message("Název položky v archivu nelze přečíst.") }
            let parts = try components(path)
            let type = archive_entry_filetype(entry)
            guard archive_entry_hardlink(entry) == nil, archive_entry_symlink(entry) == nil,
                  type == S_IFREG || type == S_IFDIR else {
                throw CommanderError.message("Archiv obsahuje odkaz nebo zvláštní položku: \(path)")
            }
            if parts.isEmpty {
                guard type == S_IFDIR else { throw CommanderError.message("Archiv obsahuje neplatný název: \(path)") }
                continue
            }
            let relative = parts.joined(separator: "/")
            guard type == S_IFDIR || filePaths.insert(relative).inserted else {
                throw CommanderError.message("Archiv obsahuje duplicitní soubor: \(relative)")
            }
            let member = ArchiveMember(path: relative, isDirectory: type == S_IFDIR,
                                       size: archive_entry_size_is_set(entry) == 1 ? archive_entry_size(entry) : nil,
                                       modified: archive_entry_mtime_is_set(entry) == 1
                                           ? Date(timeIntervalSince1970: TimeInterval(archive_entry_mtime(entry))) : nil,
                                       isEncrypted: archive_entry_is_encrypted(entry) == 1)
            if try !visit(member, entry, reader) { break }
        }
        try RegularFile.checkUnchanged(source, descriptor: input.fileDescriptor, initial: identity)
    }

    static func extract(_ source: URL, to output: URL, password: String?, maximumBytes: Int64?) throws {
        let fm = FileManager.default
        var unpacked: Int64 = 0
        let capacity = outputLimit(in: output, maximumBytes: maximumBytes)
        var directories: [(URL, Date)] = []
        try scan(source, password: password) { member, entry, reader in
            let location = output.appendingPathComponent(member.path)
            if member.isDirectory {
                try fm.createDirectory(at: location, withIntermediateDirectories: true)
                if let modified = member.modified { directories.append((location, modified)) }
            } else {
                try fm.createDirectory(at: location.deletingLastPathComponent(), withIntermediateDirectories: true)
                unpacked += try read(member, entry: entry, reader: reader, to: location, limit: capacity - unpacked)
            }
            return true
        }
        for (directory, date) in directories { try fm.setAttributes([.modificationDate: date], ofItemAtPath: directory.path) }
    }

    static func outputLimit(in directory: URL, maximumBytes: Int64?) -> Int64 {
        let capacity = (try? directory.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity) ?? Int.max
        return min(Int64(capacity), maximumBytes ?? Int64.max)
    }

    static func read(_ member: ArchiveMember, entry: OpaquePointer, reader: OpaquePointer, to output: URL, limit: Int64) throws -> Int64 {
        let limitError = CommanderError.message("Překročen limit rozbalení nebo není dost místa na disku.")
        if let declaredSize = member.size, declaredSize < 0 || declaredSize > limit { throw limitError }
        let descriptor = open(output.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
        guard descriptor >= 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
        let file = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { try? file.close() }
        var written: Int64 = 0
        var bytes = [UInt8](repeating: 0, count: 128 * 1024)
        while true {
            try Task.checkCancellation()
            let count = bytes.withUnsafeMutableBytes { archive_read_data(reader, $0.baseAddress, $0.count) }
            if count == 0 { break }
            if count < 0 { try archiveCheck(Int32(count), reader) }
            guard Int64(count) <= limit - written else { throw limitError }
            try file.write(contentsOf: Data(bytes.prefix(count)))
            written += Int64(count)
        }
        guard member.size == nil || written == member.size else {
            throw CommanderError.message("Položka v archivu je neúplná: \(member.path)")
        }
        let permissions = Int(archive_entry_perm(entry)) & 0o777
        var attributes: [FileAttributeKey: Any] = [.posixPermissions: permissions == 0 ? 0o600 : permissions]
        if let modified = member.modified { attributes[.modificationDate] = modified }
        try FileManager.default.setAttributes(attributes, ofItemAtPath: output.path)
        return written
    }

    private static func components(_ path: String) throws -> [Substring] {
        guard !path.isEmpty, !path.hasPrefix("/"), !path.contains("\\"), !path.contains(":"),
              !path.split(separator: "/").contains("..") else {
            throw CommanderError.message("Archiv obsahuje nebezpečnou cestu: \(path)")
        }
        return path.split(separator: "/").filter { $0 != "." }
    }
}

func archiveCheck(_ status: Int32, _ archive: OpaquePointer) throws {
    guard status == ARCHIVE_OK else {
        let detail = archive_error_string(archive).map { String(cString: $0) } ?? ""
        throw CommanderError.message(detail.isEmpty ? "Operace s archivem selhala." : detail)
    }
}

func validateArchivePassword(_ password: String) throws {
    guard !password.isEmpty, password.utf8.count <= 1024, !password.utf8.contains(0) else {
        throw CommanderError.message("Heslo archivu musí mít 1 až 1 024 bajtů a nesmí obsahovat nulový znak.")
    }
}
