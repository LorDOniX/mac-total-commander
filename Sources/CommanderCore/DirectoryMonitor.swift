import CoreServices
import Darwin
import Foundation

public struct DirectoryChange: Sendable {
    public let directories: Set<URL>
    public let requiresRestart: Bool
}

private struct WatchedDirectory: Sendable {
    let url: URL
    let aliases: Set<String>
    let recursive: Bool
}

private final class DirectoryMonitorContext: Sendable {
    let directories: [WatchedDirectory]
    let handler: @Sendable (DirectoryChange) -> Void

    init(directories: [WatchedDirectory], handler: @escaping @Sendable (DirectoryChange) -> Void) {
        self.directories = directories
        self.handler = handler
    }

    func receive(count: Int, paths: UnsafeMutableRawPointer, flags: UnsafePointer<FSEventStreamEventFlags>) {
        let strings = paths.assumingMemoryBound(to: UnsafePointer<CChar>.self)
        var changed = Set<URL>()
        var restart = false
        let rescanFlags = UInt32(kFSEventStreamEventFlagMustScanSubDirs | kFSEventStreamEventFlagUserDropped |
                                 kFSEventStreamEventFlagKernelDropped | kFSEventStreamEventFlagEventIdsWrapped)
        let restartFlags = UInt32(kFSEventStreamEventFlagRootChanged | kFSEventStreamEventFlagMount | kFSEventStreamEventFlagUnmount)
        for index in 0..<count {
            let flag = flags[index]
            if flag & UInt32(kFSEventStreamEventFlagHistoryDone) != 0 { continue }
            if flag & (rescanFlags | restartFlags) != 0 {
                changed.formUnion(directories.map(\.url))
                restart = restart || flag & restartFlags != 0
                continue
            }
            // Only a recursive view depends on changes more than one level below its root.
            var path = String(cString: strings[index])
            while path.count > 1 && path.last == "/" { path.removeLast() }
            for directory in directories where directory.aliases.contains(where: { root in
                DirectoryMonitor.affectsListing(eventPath: path, directoryPath: root) ||
                    (directory.recursive && path.hasPrefix(root == "/" ? "/" : root + "/"))
            }) {
                changed.insert(directory.url)
                let structural = UInt32(kFSEventStreamEventFlagItemCreated | kFSEventStreamEventFlagItemRemoved | kFSEventStreamEventFlagItemRenamed)
                if flag & structural != 0 && directory.aliases.contains(path) { restart = true }
            }
        }
        if !changed.isEmpty { handler(DirectoryChange(directories: changed, requiresRestart: restart)) }
    }
}

/// Watches a small set of displayed folders. Stream context is retained by CoreServices;
/// callbacks own immutable configuration and never access the monitor's mutable lifetime state.
public final class DirectoryMonitor: @unchecked Sendable {
    private let lock = NSLock()
    private var stream: FSEventStreamRef?
    public let fallbackDirectories: Set<URL>

    public init(directories: [URL], recursiveDirectories: Set<URL> = [],
                handler: @escaping @Sendable (DirectoryChange) -> Void) throws {
        let fm = FileManager()
        let recursive = Set(recursiveDirectories.map(Self.directoryURL))
        let watched = Set(directories.map(Self.directoryURL)).map { url in
            WatchedDirectory(url: url, aliases: [url.path, Self.physicalPath(url)], recursive: recursive.contains(url))
        }
        guard !watched.isEmpty else { throw CommanderError.message("Nejsou zadané složky ke sledování.") }
        fallbackDirectories = Set(watched.compactMap { item in
            let local = try? item.url.resourceValues(forKeys: [.volumeIsLocalKey]).volumeIsLocal
            return local == true ? nil : item.url
        })
        var roots = Set<String>()
        for item in watched {
            for path in item.aliases {
                // Watching the parent also detects replacement/deletion and re-creation of the folder itself.
                var anchor = URL(fileURLWithPath: path).deletingLastPathComponent()
                while anchor.path != "/" {
                    var isDirectory: ObjCBool = false
                    if fm.fileExists(atPath: anchor.path, isDirectory: &isDirectory), isDirectory.boolValue { break }
                    anchor.deleteLastPathComponent()
                }
                roots.insert(anchor.path)
            }
        }
        let box = DirectoryMonitorContext(directories: watched, handler: handler)
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(box).toOpaque(), retain: { pointer in
            guard let pointer else { return nil }
            _ = Unmanaged<DirectoryMonitorContext>.fromOpaque(pointer).retain()
            return UnsafeRawPointer(pointer)
        }, release: { pointer in
            if let pointer { Unmanaged<DirectoryMonitorContext>.fromOpaque(pointer).release() }
        }, copyDescription: nil)
        let flags = UInt32(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagWatchRoot | kFSEventStreamCreateFlagNoDefer)
        guard let created = FSEventStreamCreate(nil, { _, opaque, count, paths, flags, _ in
            guard let opaque else { return }
            Unmanaged<DirectoryMonitorContext>.fromOpaque(opaque).takeUnretainedValue()
                .receive(count: count, paths: paths, flags: flags)
        }, &context, Array(roots) as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.15, flags) else {
            throw CommanderError.message("Sledování změn souborů se nepodařilo spustit.")
        }
        FSEventStreamSetDispatchQueue(created, DispatchQueue(label: "cz.makudera.commander.directory-events", qos: .utility))
        guard FSEventStreamStart(created) else {
            FSEventStreamInvalidate(created)
            FSEventStreamRelease(created)
            throw CommanderError.message("Sledování změn souborů není na tomto svazku dostupné.")
        }
        stream = created
    }

    public func cancel() {
        lock.withLock {
            guard let stream else { return }
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            self.stream = nil
        }
    }
    deinit { cancel() }

    /// Explicit directory hints keep URL identity stable even while a folder is absent.
    public static func directoryURL(_ url: URL) -> URL {
        URL(fileURLWithPath: url.path, isDirectory: true)
    }

    private static func physicalPath(_ url: URL) -> String {
        var ancestor = url
        var missing: [String] = []
        while true {
            if let resolved = realpath(ancestor.path, nil) {
                defer { free(resolved) }
                let root = String(cString: resolved)
                return root + (missing.isEmpty ? "" : (root == "/" ? "" : "/") + missing.reversed().joined(separator: "/"))
            }
            if ancestor.path == "/" { return url.path }
            missing.append(ancestor.lastPathComponent)
            ancestor.deleteLastPathComponent()
        }
    }

    static func affectsListing(eventPath: String, directoryPath: String) -> Bool {
        if eventPath == directoryPath { return true }
        let parent = eventPath.lastIndex(of: "/").map { $0 == eventPath.startIndex ? "/" : String(eventPath[..<$0]) }
        if parent == directoryPath { return true }
        return eventPath == "/" || directoryPath.hasPrefix(eventPath + "/")
    }
}
