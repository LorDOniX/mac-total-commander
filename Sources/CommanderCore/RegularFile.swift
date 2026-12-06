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

    static func contentsMatch(_ left: URL, _ right: URL, isCancelled: @Sendable () -> Bool,
                                      progress: (Int64, Int64) -> Void) throws -> Bool {
        if isCancelled() { throw CancellationError() }
        let (leftHandle, leftInfo) = try open(left)
        defer { try? leftHandle.close() }
        let (rightHandle, rightInfo) = try open(right)
        defer { try? rightHandle.close() }
        var match = leftInfo.st_size == rightInfo.st_size
        var compared: Int64 = 0
        while match && compared < leftInfo.st_size {
            if isCancelled() { throw CancellationError() }
            let count = Int(min(1_048_576, leftInfo.st_size - compared))
            let a = try readBlock(leftHandle, count: count, isCancelled: isCancelled)
            let b = try readBlock(rightHandle, count: count, isCancelled: isCancelled)
            match = a == b
            compared += Int64(count)
            progress(compared, leftInfo.st_size)
        }
        if isCancelled() { throw CancellationError() }
        try checkUnchanged(left, descriptor: leftHandle.fileDescriptor, initial: leftInfo)
        try checkUnchanged(right, descriptor: rightHandle.fileDescriptor, initial: rightInfo)
        return match
    }

    private static func readBlock(_ handle: FileHandle, count: Int, isCancelled: @Sendable () -> Bool) throws -> Data {
        var bytes = Data()
        while bytes.count < count {
            if isCancelled() { throw CancellationError() }
            guard let block = try handle.read(upToCount: count - bytes.count), !block.isEmpty else {
                throw changedError()
            }
            if bytes.isEmpty { bytes = block } else { bytes.append(block) }
        }
        return bytes
    }

    /// Returns nil for oversized content, including a file that grows during the read.
    static func readToLimit(_ handle: FileHandle, limit: Int) throws -> Data? {
        var data = Data()
        while data.count <= limit {
            try Task.checkCancellation()
            let count = min(65_536, limit + 1 - data.count)
            guard let block = try handle.read(upToCount: count), !block.isEmpty else { return data }
            data.append(block)
        }
        return nil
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
