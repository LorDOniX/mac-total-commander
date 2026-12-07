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

enum ArchiveExtractor {
    static func extract(_ source: URL, to output: URL) throws {
        let (input, identity) = try RegularFile.open(source)
        defer { try? input.close() }
        guard let reader = archive_read_new() else { throw CommanderError.message("Nelze načíst archiv.") }
        defer { _ = archive_read_free(reader) }

        func check(_ status: Int32) throws {
            guard status == ARCHIVE_OK else {
                let detail = archive_error_string(reader).map { String(cString: $0) } ?? ""
                throw CommanderError.message(detail.isEmpty ? "Archiv nelze přečíst." : "Archiv nelze přečíst. \(detail)")
            }
        }

        for enable in [
            archive_read_support_filter_none, archive_read_support_filter_gzip, archive_read_support_filter_bzip2,
            archive_read_support_filter_xz, archive_read_support_format_zip, archive_read_support_format_tar,
            archive_read_support_format_7zip, archive_read_support_format_rar, archive_read_support_format_rar5
        ] {
            try check(enable(reader))
        }
        try check(archive_read_open_fd(reader, input.fileDescriptor, 65_536))

        let fm = FileManager.default
        let capacity = (try? output.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity) ?? Int.max
        var unpacked: Int64 = 0
        var bytes = [UInt8](repeating: 0, count: 128 * 1024)
        var directories: [(URL, Date)] = []
        while true {
            try Task.checkCancellation()
            var entry: OpaquePointer?
            let status = archive_read_next_header(reader, &entry)
            if status == ARCHIVE_EOF { break }
            try check(status)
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
            let location = parts.reduce(output) { $0.appendingPathComponent(String($1), isDirectory: false) }
            let modified = archive_entry_mtime_is_set(entry) == 1
                ? Date(timeIntervalSince1970: TimeInterval(archive_entry_mtime(entry))) : nil
            if type == S_IFDIR {
                try fm.createDirectory(at: location, withIntermediateDirectories: true)
                if let modified { directories.append((location, modified)) }
                continue
            }
            let declaredSize = archive_entry_size_is_set(entry) == 1 ? archive_entry_size(entry) : nil
            if let declaredSize, declaredSize < 0 || declaredSize > Int64(capacity) - unpacked {
                throw CommanderError.message("Pro rozbalení archivu není na disku dost místa.")
            }
            try fm.createDirectory(at: location.deletingLastPathComponent(), withIntermediateDirectories: true)
            let descriptor = open(location.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
            guard descriptor >= 0 else {
                throw CommanderError.message("Nelze vytvořit \(path). \(NSError(domain: NSPOSIXErrorDomain, code: Int(errno)).localizedDescription)")
            }
            let file = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
            defer { try? file.close() }
            var written: Int64 = 0
            while true {
                try Task.checkCancellation()
                let count = bytes.withUnsafeMutableBytes { archive_read_data(reader, $0.baseAddress, $0.count) }
                if count == 0 { break }
                if count < 0 { try check(Int32(count)) }
                guard Int64(count) <= Int64(capacity) - unpacked else {
                    throw CommanderError.message("Pro rozbalení archivu není na disku dost místa.")
                }
                try file.write(contentsOf: Data(bytes.prefix(count)))
                unpacked += Int64(count)
                written += Int64(count)
            }
            guard declaredSize == nil || written == declaredSize else {
                throw CommanderError.message("Položka v archivu je neúplná: \(path)")
            }
            let permissions = Int(archive_entry_perm(entry)) & 0o777
            var attributes: [FileAttributeKey: Any] = [.posixPermissions: permissions == 0 ? 0o600 : permissions]
            if let modified { attributes[.modificationDate] = modified }
            try fm.setAttributes(attributes, ofItemAtPath: location.path)
        }
        for (directory, date) in directories { try fm.setAttributes([.modificationDate: date], ofItemAtPath: directory.path) }
        try RegularFile.checkUnchanged(source, descriptor: input.fileDescriptor, initial: identity)
    }

    private static func components(_ path: String) throws -> [Substring] {
        guard !path.isEmpty, !path.hasPrefix("/"), !path.contains("\\"), !path.contains(":"),
              !path.split(separator: "/").contains("..") else {
            throw CommanderError.message("Archiv obsahuje nebezpečnou cestu: \(path)")
        }
        return path.split(separator: "/").filter { $0 != "." }
    }
}
