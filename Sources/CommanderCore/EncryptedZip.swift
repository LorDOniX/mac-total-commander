import CArchive
import Darwin
import Foundation

enum EncryptedZip {
    static func pack(_ sources: [URL], to output: URL, password: String) throws {
        try validateArchivePassword(password)
        let descriptor = open(output.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
        guard descriptor >= 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
        defer { _ = close(descriptor) }
        guard let writer = archive_write_new() else { throw CommanderError.message("Nelze založit ZIP.") }
        defer { _ = archive_write_free(writer) }
        try archiveCheck(archive_write_set_format_zip(writer), writer)
        try archiveCheck(archive_write_set_format_option(writer, "zip", "encryption", "aes256"), writer)
        try archiveCheck(archive_write_set_passphrase(writer, password), writer)
        try archiveCheck(archive_write_open_fd(writer, descriptor), writer)
        var pending = sources.reversed().map { ($0, $0.lastPathComponent) }
        let fm = FileManager.default
        while let (source, name) = pending.popLast() {
            try Task.checkCancellation()
            var info = stat()
            guard lstat(source.path, &info) == 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
            let type = info.st_mode & S_IFMT
            guard type == S_IFREG || type == S_IFDIR else {
                throw CommanderError.message("Šifrovaný ZIP přijímá běžné soubory a složky: \(source.path)")
            }
            guard !name.contains("\\"), !name.contains(":") else {
                throw CommanderError.message("Název položky nelze bezpečně uložit: \(name)")
            }
            guard let entry = archive_entry_new() else { throw CommanderError.message("Nelze vytvořit položku ZIPu.") }
            defer { archive_entry_free(entry) }
            archive_entry_set_pathname_utf8(entry, type == S_IFDIR ? name + "/" : name)
            archive_entry_set_filetype(entry, UInt32(type))
            archive_entry_set_size(entry, type == S_IFDIR ? 0 : Int64(info.st_size))
            archive_entry_set_perm(entry, info.st_mode & 0o777)
            archive_entry_set_mtime(entry, info.st_mtimespec.tv_sec, info.st_mtimespec.tv_nsec)
            try archiveCheck(archive_write_header(writer, entry), writer)
            if type == S_IFDIR {
                let children = try fm.contentsOfDirectory(at: source, includingPropertiesForKeys: nil)
                pending.append(contentsOf: children.reversed().map { ($0, name + "/" + $0.lastPathComponent) })
            } else {
                let (handle, version) = try RegularFile.open(source)
                defer { try? handle.close() }
                guard version.st_ino == info.st_ino, version.st_dev == info.st_dev, version.st_size == info.st_size else {
                    throw RegularFile.changedError()
                }
                var written: Int64 = 0
                while let data = try handle.read(upToCount: 128 * 1024), !data.isEmpty {
                    try Task.checkCancellation()
                    guard Int64(data.count) <= Int64(info.st_size) - written else { throw RegularFile.changedError() }
                    let length = data.withUnsafeBytes { archive_write_data(writer, $0.baseAddress, $0.count) }
                    if length < 0 { try archiveCheck(Int32(length), writer) }
                    guard length == data.count else { throw CommanderError.message("Do ZIPu se nepodařilo zapsat všechna data.") }
                    written += Int64(length)
                }
                try RegularFile.checkUnchanged(source, descriptor: handle.fileDescriptor, initial: version)
                guard written == info.st_size else { throw RegularFile.changedError() }
            }
        }
        try archiveCheck(archive_write_close(writer), writer)
    }
}
