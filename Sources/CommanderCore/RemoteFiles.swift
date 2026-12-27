import Darwin
import Foundation

public enum FileLocation: Sendable {
    case local(URL)
    case remote(RemoteSession, String)

    public var path: String {
        switch self { case .local(let url): url.path; case .remote(_, let path): path }
    }
    public var display: String {
        switch self {
        case .local(let url): url.path
        case .remote(let session, let path): "\(session.profile.transport.rawValue) · \(session.profile.host)\(path)"
        }
    }
    var url: URL {
        switch self { case .local(let url): url; case .remote(let session, let path): session.url(path) }
    }
}

public enum RemoteFiles {
    public static func transfer(_ files: [FileLocation], to directory: FileLocation, kind: TransferKind,
                                collision: TransferCollision) throws -> OperationReport {
        guard let first = files.first else { return OperationReport() }
        if case .remote(let session, _) = first, let archive = session.archive, case .local(let target) = directory {
            guard kind == .copy else { throw CommanderError.message("Obsah archivu je jen ke čtení.") }
            try archive.checkUnchanged()
            return try FileOperations.extractArchiveMembers(files.map(\.path), from: archive.archive, to: target, collision: collision,
                                                            password: archive.password, maximumBytes: archive.maximumBytes) { session.url($0) }
        }
        return try withStorages(first, directory) { origin, destination, sameStorage in
            guard destination.writable, kind != .move || origin.writable else {
                throw CommanderError.message("Poskytovatel umožňuje pouze kopírování ze zdroje.")
            }
            var report = OperationReport()
            var reserved = Set(try destination.list(directory.path).map(\.name))
            let workspace = try RemoteProcess.privateDirectory()
            defer { try? FileManager.default.removeItem(at: workspace) }
            for file in files {
                try Task.checkCancellation()
                let source = file.path
                do {
                    guard RemotePath.parent(source) != source else { throw CommanderError.message("Kořen nelze přenést.") }
                    let name = (source as NSString).lastPathComponent
                    guard let item = try origin.item(source) else { throw CommanderError.message("Zdroj neexistuje.") }
                    if sameStorage {
                        let sameFolder = try origin.canonical(RemotePath.parent(source)) == destination.canonical(directory.path)
                        if sameFolder && (kind == .move || collision != .keepBoth) {
                            throw CommanderError.message("Zdroj a cíl jsou ve stejné složce.")
                        }
                        if item.kind == .directory {
                            let canonicalSource = try origin.canonical(source)
                            let canonicalDestination = try destination.canonical(directory.path)
                            guard canonicalSource != canonicalDestination, !canonicalDestination.hasPrefix(canonicalSource + "/") else {
                                throw CommanderError.message("Složku nelze přenést do jejího potomka.")
                            }
                        }
                    }
                    var targetName = name
                    if reserved.contains(name) {
                        switch collision {
                        case .fail: throw CommanderError.message("Cíl už existuje: \(name)")
                        case .skip, .ask: report.skipped.append(file.url); continue
                        case .keepBoth:
                            var number = 2
                            while reserved.contains(targetName) {
                                let suffix = item.kind == .directory ? "" : (name as NSString).pathExtension
                                let stem = suffix.isEmpty ? name : (name as NSString).deletingPathExtension
                                targetName = "\(stem) (\(number))" + (suffix.isEmpty ? "" : ".\(suffix)")
                                number += 1
                            }
                        }
                    }
                    let target = try destination.child(directory.path, targetName)
                    if sameStorage && kind == .move {
                        try destination.publish(source, as: target)
                    } else {
                        let tree = try inventory(origin, at: source, item: item)
                        let staging = try destination.child(directory.path, ".commander-upload-\(UUID().uuidString)")
                        var published = false
                        do {
                            for entry in tree {
                                let from = try treePath(origin, root: source, components: entry.components)
                                let to = try treePath(destination, root: staging, components: entry.components)
                                if entry.item.kind == .directory { try destination.makeDirectory(to) }
                                else {
                                    let local = try scratchFile(in: workspace)
                                    defer { try? FileManager.default.removeItem(at: local) }
                                    try origin.download(from, to: local)
                                    try verifySize(local, expected: entry.item.size)
                                    try destination.upload(local, to: to)
                                }
                            }
                            try verifyTree(destination, root: staging, expected: tree)
                            try destination.publish(staging, as: target)
                            published = true
                            if kind == .move {
                                if item.kind == .directory, !origin.removesOnlyEmptyDirectories {
                                    try removePublishedDirectory(origin, source: source, tree: tree)
                                } else {
                                    try deleteKnownTree(origin, root: source, tree: tree)
                                }
                            }
                        } catch {
                            if !published {
                                do {
                                    if let pending = try destination.item(staging) {
                                        try removeTree(destination, path: staging, item: pending)
                                    }
                                } catch { report.failures.append("Zkontrolujte dočasnou cestu \(staging). \(error.localizedDescription)") }
                            } else {
                                report.failures.append("Kopie už je v cíli \(target). Odstranění zdroje se nepodařilo dokončit.")
                            }
                            throw error
                        }
                    }
                    reserved.insert(targetName)
                    report.completed.append(file.url)
                } catch is CancellationError {
                    report.cancelled = true
                    break
                } catch {
                    report.failures.append("\((file.path as NSString).lastPathComponent): \(error.localizedDescription)")
                }
            }
            return report
        }
    }

    public static func delete(_ session: RemoteSession, paths: [String]) throws -> OperationReport {
        try session.withTransport { transport in
            let storage = Storage.remote(transport)
            var report = OperationReport()
            for path in paths {
                do {
                    let path = try RemotePath.resolve(path)
                    guard path != "/", let item = try storage.item(path) else {
                        throw CommanderError.message("Položka neexistuje nebo je kořenem serveru.")
                    }
                    try removeTree(storage, path: path, item: item)
                    report.completed.append(session.url(path))
                } catch { report.failures.append("\(path): \(error.localizedDescription)") }
            }
            return report
        }
    }

    public static func rename(_ session: RemoteSession, path: String, to name: String) throws {
        let path = try RemotePath.resolve(path)
        guard path != "/" else { throw CommanderError.message("Kořen serveru nelze přejmenovat.") }
        let target = try RemotePath.child(RemotePath.parent(path), name)
        guard path != target else { return }
        try session.withTransport { try Storage.remote($0).publish(path, as: target) }
    }

    public static func create(_ session: RemoteSession, in directory: String, name: String, folder: Bool) throws {
        let target = try RemotePath.child(directory, name)
        if folder {
            try session.withTransport { try $0.makeDirectory(target) }
        } else {
            let workspace = try RemoteProcess.privateDirectory()
            defer { try? FileManager.default.removeItem(at: workspace) }
            let local = try scratchFile(in: workspace)
            try session.withTransport { transport in
                let storage = Storage.remote(transport)
                try uploadVerified(local, to: target, storage: storage, replacing: nil)
            }
        }
    }

    public struct Edit: Identifiable, Sendable {
        public let id = UUID()
        public let session: RemoteSession
        public let remotePath: String
        public let localURL: URL
        public let digest: String
    }

    public static func checkout(_ session: RemoteSession, path: String) throws -> Edit {
        let path = try RemotePath.resolve(path)
        let workspace = try RemoteProcess.privateDirectory()
        do {
            let name = (path as NSString).lastPathComponent
            try FileOperations.validateName(name)
            let local = workspace.appendingPathComponent(name)
            try Data().write(to: local, options: .withoutOverwriting)
            try session.withTransport { transport in
                let storage = Storage.remote(transport)
                guard let item = try storage.item(path), item.kind == .file else {
                    throw CommanderError.message("Vyberte běžný soubor na serveru.")
                }
                try storage.download(path, to: local)
                // Archives may omit the size; the extractor has checked the member itself.
                if session.archive == nil || item.size >= 0 { try verifySize(local, expected: item.size) }
            }
            return Edit(session: session, remotePath: path, localURL: local, digest: try fingerprint(local))
        } catch { try? FileManager.default.removeItem(at: workspace); throw error }
    }

    public static func save(_ edit: Edit) throws -> Edit {
        let workspace = try RemoteProcess.privateDirectory()
        defer { try? FileManager.default.removeItem(at: workspace) }
        let snapshot = workspace.appendingPathComponent("edit")
        try FileManager.default.copyItem(at: edit.localURL, to: snapshot)
        let digest = try fingerprint(snapshot)
        if digest == edit.digest { return edit }
        try edit.session.withTransport { transport in
            try uploadVerified(snapshot, to: edit.remotePath, storage: .remote(transport), replacing: edit.digest)
        }
        return Edit(session: edit.session, remotePath: edit.remotePath, localURL: edit.localURL, digest: digest)
    }

    public static func fingerprint(_ url: URL) throws -> String {
        let result = ChecksumService.calculate([url], algorithm: .sha256).results.first
        guard let digest = result?.digest else { throw CommanderError.message(result?.error ?? "Soubor nelze přečíst.") }
        return digest
    }

    private static func uploadVerified(_ local: URL, to target: String, storage: Storage, replacing original: String?) throws {
        let parent = RemotePath.parent(target)
        let staging = try storage.child(parent, ".commander-upload-\(UUID().uuidString)")
        var published = false
        defer { if !published { try? storage.remove(staging, directory: false) } }
        try storage.upload(local, to: staging)
        guard let pending = try storage.item(staging) else { throw CommanderError.message("Server dočasnou kopii nezobrazil.") }
        try verifySize(local, expected: pending.size)
        if let original {
            let workspace = try RemoteProcess.privateDirectory()
            defer { try? FileManager.default.removeItem(at: workspace) }
            let current = try scratchFile(in: workspace)
            guard let item = try storage.item(target), item.kind == .file else { throw CommanderError.message("Soubor na serveru se změnil.") }
            try storage.download(target, to: current)
            guard try fingerprint(current) == original else {
                throw CommanderError.message("Soubor byl na serveru mezitím změněn. Místní úpravy zůstaly uložené v pracovní kopii.")
            }
            let backup = try storage.child(parent, ".commander-backup-\(UUID().uuidString)")
            try storage.publish(target, as: backup)
            do {
                let verifiedBackup = try scratchFile(in: workspace)
                try storage.download(backup, to: verifiedBackup)
                guard try fingerprint(verifiedBackup) == original else {
                    throw CommanderError.message("Soubor se změnil během ukládání. Místní úpravy zůstaly v pracovní kopii.")
                }
                try storage.publish(staging, as: target)
            }
            catch {
                do { try storage.publish(backup, as: target) }
                catch { throw CommanderError.message("Uložení selhalo. Původní soubor zůstal na serveru v \(backup).") }
                throw error
            }
            published = true
            // A backup that cannot be removed remains recoverable on the server.
            try? storage.remove(backup, directory: false)
        } else {
            try storage.publish(staging, as: target)
            published = true
        }
    }

    private struct TreeEntry {
        let components: [String]
        let item: RemoteItem
    }

    private static func inventory(_ storage: Storage, at root: String, item: RemoteItem,
                                  regularOnly: Bool = true) throws -> [TreeEntry] {
        var todo = [TreeEntry(components: [], item: item)]
        var result: [TreeEntry] = []
        while let entry = todo.popLast() {
            try Task.checkCancellation()
            result.append(entry)
            if entry.item.kind == .directory {
                guard entry.item.canTraverse, entry.components.count < 256 else {
                    throw CommanderError.message("Typ nebo hloubku podsložky nelze bezpečně ověřit: \(entry.item.name).")
                }
                let path = try treePath(storage, root: root, components: entry.components)
                todo += try storage.list(path).map { TreeEntry(components: entry.components + [$0.name], item: $0) }
            } else if regularOnly && entry.item.kind != .file {
                throw CommanderError.message("Přenos této položky vyžaduje běžný soubor nebo složku: \(entry.item.name).")
            }
        }
        return result
    }

    private static func removeTree(_ storage: Storage, path: String, item: RemoteItem) throws {
        let tree = try inventory(storage, at: path, item: item, regularOnly: false)
        try deleteKnownTree(storage, root: path, tree: tree)
    }

    /// DAV collection DELETE is inherently recursive. After publishing the copy, isolate the source under
    /// a private name, verify that it still contains the original inventory, then remove known entries.
    private static func removePublishedDirectory(_ storage: Storage, source: String, tree: [TreeEntry]) throws {
        let isolated = try storage.child(RemotePath.parent(source), ".commander-move-" + UUID().uuidString)
        try storage.publish(source, as: isolated)
        do {
            guard let root = try storage.item(isolated), root.kind == .directory else {
                throw CommanderError.message("Přesunutá zdrojová složka se změnila.")
            }
            let current = try inventory(storage, at: isolated, item: root)
            let byPath = Dictionary(grouping: current, by: \.components)
            guard current.count == tree.count, tree.allSatisfy({ entry in
                guard let matches = byPath[entry.components], matches.count == 1, let match = matches.first else { return false }
                return entry.item.kind == .directory ? match.item.kind == .directory : entry.item == match.item
            }) else {
                throw CommanderError.message("Zdroj se během přesunu změnil.")
            }
        } catch {
            do { try storage.publish(isolated, as: source) }
            catch { throw CommanderError.message("Zdroj nelze vrátit na původní místo. Zůstal v \(isolated).") }
            throw error
        }
        do { try deleteKnownTree(storage, root: isolated, tree: tree) }
        catch { throw CommanderError.message("Zbytky zdroje zůstaly v \(isolated). \(error.localizedDescription)") }
    }

    private static func deleteKnownTree(_ storage: Storage, root: String, tree: [TreeEntry]) throws {
        for entry in tree.reversed() {
            let path = try treePath(storage, root: root, components: entry.components)
            if entry.item.kind != .directory {
                guard try storage.item(path) == entry.item else {
                    throw CommanderError.message("Zdroj se během operace změnil: \(path)")
                }
            }
            try storage.remove(path, directory: entry.item.kind == .directory)
        }
    }

    private static func verifyTree(_ storage: Storage, root: String, expected: [TreeEntry]) throws {
        guard let item = try storage.item(root) else { throw CommanderError.message("Dočasná kopie chybí.") }
        let actual = try inventory(storage, at: root, item: item)
        let indexed = Dictionary(grouping: actual, by: \.components)
        guard actual.count == expected.count, expected.allSatisfy({ entry in
            guard let found = indexed[entry.components]?.first else { return false }
            return entry.item.kind == found.item.kind && (entry.item.kind == .directory || entry.item.size == found.item.size)
        }) else { throw CommanderError.message("Dočasná kopie má jiný obsah nebo velikost.") }
    }

    private static func treePath(_ storage: Storage, root: String, components: [String]) throws -> String {
        try components.reduce(root) { try storage.child($0, $1) }
    }

    private static func scratchFile(in directory: URL) throws -> URL {
        let file = directory.appendingPathComponent(UUID().uuidString)
        try Data().write(to: file, options: .withoutOverwriting)
        return file
    }

    private static func verifySize(_ local: URL, expected: Int64) throws {
        guard expected >= 0, try local.resourceValues(forKeys: [.fileSizeKey]).fileSize.map(Int64.init) == expected else {
            throw CommanderError.message("Velikost kopie neodpovídá zdroji.")
        }
    }

    private static func withStorages<T>(_ source: FileLocation, _ target: FileLocation,
                                        _ work: (Storage, Storage, Bool) throws -> T) throws -> T {
        switch (source, target) {
        case (.local, .local): return try work(.local, .local, true)
        case (.local, .remote(let remote, _)): return try remote.withTransport { try work(.local, .remote($0), false) }
        case (.remote(let remote, _), .local): return try remote.withTransport { try work(.remote($0), .local, false) }
        case (.remote(let origin, _), .remote(let destination, _)):
            return try origin.withTransport { first in
                if origin.usesSameStorage(as: destination) { return try work(.remote(first), .remote(first), true) }
                return try destination.withTransport { try work(.remote(first), .remote($0), false) }
            }
        }
    }
}

private enum Storage {
    case local, remote(any RemoteTransport)

    var removesOnlyEmptyDirectories: Bool {
        if case .remote(let client) = self { return client.removesOnlyEmptyDirectories }
        return true
    }

    var writable: Bool {
        if case .remote(let client) = self { return client.writable }
        return true
    }

    func child(_ parent: String, _ name: String) throws -> String {
        switch self {
        case .local: try FileOperations.validateName(name); return URL(fileURLWithPath: parent).appendingPathComponent(name).path
        case .remote: return try RemotePath.child(parent, name)
        }
    }

    func canonical(_ path: String) throws -> String {
        switch self {
        case .local: URL(fileURLWithPath: path).resolvingSymlinksInPath().standardizedFileURL.path
        case .remote(let client): try client.canonicalPath(path)
        }
    }

    func list(_ path: String) throws -> [RemoteItem] {
        switch self {
        case .local:
            return try DirectoryReader.read(URL(fileURLWithPath: path), showHidden: true).map {
                RemoteItem($0.name, kind: $0.isSymbolicLink ? .link : $0.isDirectory ? .directory : .file,
                           size: $0.size, modified: $0.modified, permissions: $0.ownerPermissions, owner: $0.owner, group: $0.group)
            }
        case .remote(let client): return try client.list(path)
        }
    }

    func item(_ path: String) throws -> RemoteItem? {
        let parent = RemotePath.parent(path)
        let name = (path as NSString).lastPathComponent
        let entries = try list(parent)
        if let exact = entries.first(where: { $0.name.utf8.elementsEqual(name.utf8) }) { return exact }
        let canonical = entries.filter { $0.name == name }
        guard canonical.count <= 1 else { throw CommanderError.message("Server vrátil více variant názvu \(name).") }
        return canonical.first
    }

    func makeDirectory(_ path: String) throws {
        switch self {
        case .local: try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: false)
        case .remote(let client): try client.makeDirectory(path)
        }
    }

    func download(_ path: String, to local: URL) throws {
        switch self {
        case .local:
            let (input, initial) = try RegularFile.open(URL(fileURLWithPath: path))
            defer { try? input.close() }
            let output = try FileHandle(forWritingTo: local)
            defer { try? output.close() }
            while let data = try input.read(upToCount: 1_048_576), !data.isEmpty {
                try Task.checkCancellation()
                try output.write(contentsOf: data)
            }
            try RegularFile.checkUnchanged(URL(fileURLWithPath: path), descriptor: input.fileDescriptor, initial: initial)
        case .remote(let client): try client.download(path, to: local)
        }
    }

    func upload(_ local: URL, to path: String) throws {
        switch self {
        case .local: try FileManager.default.copyItem(at: local, to: URL(fileURLWithPath: path))
        case .remote(let client): try client.upload(local, to: path)
        }
    }

    func remove(_ path: String, directory: Bool) throws {
        switch self {
        case .local:
            let status = directory ? rmdir(path) : unlink(path)
            if status != 0 { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
        case .remote(let client): try client.remove(path, directory: directory)
        }
    }

    func publish(_ source: String, as target: String) throws {
        switch self {
        case .local:
            guard renamex_np(source, target, UInt32(RENAME_EXCL)) == 0 else {
                throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
            }
        case .remote(let client):
            guard try item(target) == nil else { throw CommanderError.message("Cíl už existuje: \(target)") }
            try client.rename(source, to: target)
        }
    }
}
