import Darwin
import Foundation

public struct FileMetadata: Sendable {
    public struct Dates: Sendable {
        public var creation: Date?
        public var modification: Date?
        public var access: Date?
        public init(creation: Date? = nil, modification: Date? = nil, access: Date? = nil) {
            self.creation = creation
            self.modification = modification
            self.access = access
        }
        public var isEmpty: Bool { creation == nil && modification == nil && access == nil }
    }

    public enum Change: Sendable {
        case dates(Dates)
        case permissions(UInt16)
    }

    public struct Item: Identifiable, Sendable {
        public var id: URL { url }
        public let url: URL
        public let mode: UInt16
        public let dates: Dates
        private let version: TransferFileIdentity

        public init(_ url: URL) throws {
            guard RegularFile.validURL(url), let version = TransferFileIdentity(url), version.isRegular || version.isDirectory else {
                throw CommanderError.message("Vyberte běžné soubory nebo složky bez symbolických odkazů.")
            }
            var info = stat()
            guard lstat(url.path, &info) == 0 else { throw Self.posixError() }
            self.url = url
            self.version = version
            self.mode = UInt16(info.st_mode & 0o777)
            self.dates = Dates(creation: Self.date(info.st_birthtimespec), modification: Self.date(info.st_mtimespec),
                               access: Self.date(info.st_atimespec))
        }

        fileprivate func update(_ change: Change) throws {
            guard TransferFileIdentity(url) == version else { throw RegularFile.changedError() }
            let descriptor = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
            guard descriptor >= 0 else { throw Self.posixError() }
            defer { _ = close(descriptor) }
            var info = stat()
            guard fstat(descriptor, &info) == 0 else { throw Self.posixError() }
            guard info.st_dev == version.device, info.st_ino == version.inode, info.st_mode == version.mode else {
                throw RegularFile.changedError()
            }
            switch change {
            case .permissions(let mode):
                guard mode <= 0o777 else { throw CommanderError.message("Zadejte oprávnění v rozsahu 000 až 777.") }
                // Preserve special mode bits, which this dialog does not edit.
                guard fchmod(descriptor, (info.st_mode & 0o7000) | mode_t(mode)) == 0 else { throw Self.posixError() }
            case .dates(let dates):
                guard !dates.isEmpty else { return }
                var attributes = attrlist()
                attributes.bitmapcount = UInt16(ATTR_BIT_MAP_COUNT)
                var times: [timespec] = []
                for (value, bit) in [(dates.creation, ATTR_CMN_CRTIME), (dates.modification, ATTR_CMN_MODTIME),
                                     (dates.access, ATTR_CMN_ACCTIME)] {
                    if let value {
                        let time = value.timeIntervalSince1970
                        let seconds = floor(time)
                        guard time.isFinite, seconds > Double(Int.min), seconds < Double(Int.max) else {
                            throw CommanderError.message("Čas je mimo podporovaný rozsah.")
                        }
                        attributes.commonattr |= UInt32(bit)
                        times.append(timespec(tv_sec: Int(seconds), tv_nsec: Int((time - seconds) * 1_000_000_000)))
                    }
                }
                let result = times.withUnsafeMutableBytes { fsetattrlist(descriptor, &attributes, $0.baseAddress, $0.count, 0) }
                guard result == 0 else { throw Self.posixError() }
            }
        }

        private static func date(_ value: timespec) -> Date {
            Date(timeIntervalSince1970: Double(value.tv_sec) + Double(value.tv_nsec) / 1_000_000_000)
        }

        private static func posixError() -> NSError { NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
    }

    public static func apply(_ change: Change, to items: [Item]) -> OperationReport {
        var report = OperationReport()
        for item in items {
            do { try item.update(change); report.completed.append(item.url) }
            catch { report.failures.append("\(item.url.path): \(error.localizedDescription)") }
        }
        return report
    }

    public static func extendedAttributeNames(_ url: URL) -> [String] {
        guard RegularFile.validURL(url) else { return [] }
        let length = listxattr(url.path, nil, 0, XATTR_NOFOLLOW)
        guard length > 0, length <= 1_048_576 else { return [] }
        var data = Data(count: length)
        let received = data.withUnsafeMutableBytes { buffer in
            listxattr(url.path, buffer.baseAddress?.assumingMemoryBound(to: CChar.self), buffer.count, XATTR_NOFOLLOW)
        }
        guard received > 0 else { return [] }
        return data.prefix(received).split(separator: 0).compactMap { String(data: Data($0), encoding: .utf8) }.sorted()
    }
}
