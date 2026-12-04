import Darwin
import Foundation

// Used by operations that need a stable read without following the final path component.
enum RegularFile {
    static func validURL(_ url: URL) -> Bool {
        url.isFileURL && (url.host == nil || url.host == "" || url.host == "localhost") && !url.path.utf8.contains(0)
    }

    static func open(_ url: URL) throws -> (FileHandle, stat) {
        guard validURL(url) else { throw CommanderError.message("Podporovány jsou pouze místní soubory.") }
        var info = stat()
        guard lstat(url.path, &info) == 0 else { throw posixError() }
        let typeError = CommanderError.message("Vyberte běžný soubor. Složky, odkazy a speciální soubory se nečtou.")
        guard info.st_mode & S_IFMT == S_IFREG else { throw typeError }
        let descriptor = Darwin.open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard descriptor >= 0 else { throw posixError() }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        guard fstat(descriptor, &info) == 0 else { throw posixError() }
        guard info.st_mode & S_IFMT == S_IFREG else { throw typeError }
        return (handle, info)
    }

    static func checkUnchanged(_ url: URL, descriptor: Int32, initial: stat) throws {
        var final = stat()
        var path = stat()
        guard fstat(descriptor, &final) == 0, lstat(url.path, &path) == 0,
              path.st_mode & S_IFMT == S_IFREG,
              sameVersion(initial, final), sameVersion(initial, path) else { throw changedError() }
    }

    private static func sameVersion(_ a: stat, _ b: stat) -> Bool {
        a.st_dev == b.st_dev && a.st_ino == b.st_ino && a.st_size == b.st_size &&
        a.st_mtimespec.tv_sec == b.st_mtimespec.tv_sec && a.st_mtimespec.tv_nsec == b.st_mtimespec.tv_nsec &&
        a.st_ctimespec.tv_sec == b.st_ctimespec.tv_sec && a.st_ctimespec.tv_nsec == b.st_ctimespec.tv_nsec
    }

    static func changedError() -> CommanderError { .message("Soubor se během čtení změnil. Spusťte operaci znovu.") }
    private static func posixError() -> NSError { NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
}
