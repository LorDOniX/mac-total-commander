import Foundation

extension DirectoryReader {
    public struct RecursiveFiles: Sendable {
        public let entries: [FileEntry]
        public let skipped: Int
    }

    public static func readRecursiveFiles(_ root: URL, showHidden: Bool) throws -> RecursiveFiles {
        var skipped = 0
        var rootError: (any Error)?
        let keys: [URLResourceKey] = [
            .isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey
        ]
        let options: FileManager.DirectoryEnumerationOptions = showHidden ? [] : [.skipsHiddenFiles]
        guard let enumerator = FileManager.default.enumerator(
            at: root, includingPropertiesForKeys: keys, options: options,
            errorHandler: { url, error in
                if url.standardizedFileURL.path == root.standardizedFileURL.path {
                    rootError = error
                    return false
                }
                skipped += 1
                return true
            }
        ) else { throw CommanderError.message("Složku nelze prohledat: \(root.path)") }

        var files: [FileEntry] = []
        while let url = enumerator.nextObject() as? URL {
            try Task.checkCancellation()
            do {
                let values = try url.resourceValues(forKeys: Set(keys))
                if values.isSymbolicLink == true { enumerator.skipDescendants() }
                guard values.isDirectory != true,
                      values.isRegularFile == true || values.isSymbolicLink == true else { continue }
                files.append(try FileEntry(url: url))
            } catch { skipped += 1 }
        }
        try Task.checkCancellation()
        if let rootError { throw rootError }
        return RecursiveFiles(entries: files, skipped: skipped)
    }
}
