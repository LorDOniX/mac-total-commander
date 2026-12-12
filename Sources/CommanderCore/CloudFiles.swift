import Darwin
import Foundation

public enum CloudFiles {
    public enum Availability: String, Sendable {
        case local = "Místní kopie"
        case online = "Jen online"
        case downloading = "Stahuje se"
    }

    private static let home = FileManager.default.homeDirectoryForCurrentUser
    private static let cloudStorage = home.appendingPathComponent("Library/CloudStorage", isDirectory: true)
    private static let mobileDocuments = home.appendingPathComponent("Library/Mobile Documents", isDirectory: true)

    public static func locations() -> [URL] {
        let fm = FileManager.default
        let others = (try? DirectoryReader.readFolders(cloudStorage, showHidden: false)) ?? []
        let drive = mobileDocuments.appendingPathComponent("com~apple~CloudDocs", isDirectory: true)
        var directory = ObjCBool(false)
        if fm.fileExists(atPath: drive.path, isDirectory: &directory), directory.boolValue { return [drive] + others }
        return others
    }

    public static func name(_ url: URL) -> String {
        url.lastPathComponent == "com~apple~CloudDocs" ? "iCloud Drive" : url.lastPathComponent
    }

    public static func availability(_ url: URL) -> Availability {
        guard url.isFileURL, [cloudStorage.path, mobileDocuments.path].contains(where: { url.path.hasPrefix($0 + "/") }) else { return .local }
        let keys: Set<URLResourceKey> = [.ubiquitousItemDownloadingStatusKey, .ubiquitousItemIsDownloadingKey]
        if let values = try? url.resourceValues(forKeys: keys) {
            if values.ubiquitousItemIsDownloading == true { return .downloading }
            if values.ubiquitousItemDownloadingStatus == .notDownloaded { return .online }
        }
        var info = stat()
        if lstat(url.path, &info) == 0, info.st_flags & UInt32(SF_DATALESS) != 0 { return .online }
        return .local
    }

    public static func materialize(_ files: [URL]) -> OperationReport {
        var result = OperationReport()
        for url in files {
            do {
                try Task.checkCancellation()
                let values = try url.resourceValues(forKeys: [.isUbiquitousItemKey, .isRegularFileKey, .isSymbolicLinkKey])
                guard values.isRegularFile == true, values.isSymbolicLink == false else {
                    throw CommanderError.message("Vyberte běžné cloudové soubory.")
                }
                if values.isUbiquitousItem == true {
                    try FileManager.default.startDownloadingUbiquitousItem(at: url)
                } else {
                    var coordinationError: NSError?
                    var reading: Result<Void, Error>?
                    NSFileCoordinator().coordinate(readingItemAt: url, options: .withoutChanges, error: &coordinationError) { coordinated in
                        reading = Result {
                            let (handle, _) = try RegularFile.open(coordinated)
                            defer { try? handle.close() }
                            _ = try handle.read(upToCount: 1)
                        }
                    }
                    if let coordinationError { throw coordinationError }
                    guard let reading else { throw CommanderError.message("Poskytovatel soubor nezpřístupnil.") }
                    try reading.get()
                }
                result.completed.append(url)
            } catch is CancellationError {
                result.cancelled = true
                break
            } catch { result.failures.append("\(url.lastPathComponent): \(error.localizedDescription)") }
        }
        return result
    }
}
