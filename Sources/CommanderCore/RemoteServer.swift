import CryptoKit
import Darwin
import Foundation

public enum RemoteProtocol: String, Codable, CaseIterable, Sendable {
    case sftp = "SFTP", ftp = "FTP", ftps = "FTPS", webDAV = "WebDAV (HTTPS)", webDAVHTTP = "WebDAV (HTTP)"
    case android = "Android (ADB)", provider = "Externí poskytovatel", archive = "Archiv"

    public static var serverProtocols: [Self] { [.sftp, .ftp, .ftps, .webDAV, .webDAVHTTP] }
    public var isWebDAV: Bool { self == .webDAV || self == .webDAVHTTP }
    public var defaultPort: Int {
        switch self {
        case .sftp: 22
        case .ftp, .ftps: 21
        case .webDAV: 443
        case .webDAVHTTP: 80
        case .android, .provider, .archive: 0
        }
    }
}

public struct ServerProfile: Identifiable, Codable, Equatable, Sendable {
    public var id = UUID()
    public var name = ""
    public var transport = RemoteProtocol.sftp
    public var host = ""
    public var port = 22
    public var username = ""
    public var initialDirectory = "/"
    public var webDAVBasePath: String?
    public var hostKey: SSHHostKey?

    public init() {}

    public func validate() throws {
        let hostCharacters = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789.-:")
        guard !host.isEmpty, !host.hasPrefix("-"), host.unicodeScalars.allSatisfy(hostCharacters.contains),
              (transport.isWebDAV || !username.isEmpty), !username.contains(":"), Self.validCredential(username),
              RemoteProtocol.serverProtocols.contains(transport), (1...65535).contains(port) else {
            throw CommanderError.message("Zkontrolujte adresu serveru, port a uživatelské jméno.")
        }
        _ = try RemotePath.resolve(initialDirectory)
        if transport.isWebDAV { _ = try RemotePath.resolve(webDAVBasePath ?? "/") }
    }

    public static func validCredential(_ text: String) -> Bool {
        text.utf8.count <= 1024 && !text.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
    }
}

public struct SSHHostKey: Codable, Equatable, Sendable {
    let type: String
    let encoded: String

    public var fingerprint: String {
        guard let data = Data(base64Encoded: encoded) else { return "—" }
        return "SHA256:" + Data(SHA256.hash(data: data)).base64EncodedString().replacingOccurrences(of: "=", with: "")
    }

    public static func scan(_ profile: ServerProfile) throws -> SSHHostKey {
        try profile.validate()
        let data = try RemoteProcess.run("/usr/bin/ssh-keyscan", ["-T", "6", "-p", String(profile.port), profile.host])
        let keys = String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline).compactMap { line -> SSHHostKey? in
            let parts = line.split(whereSeparator: \.isWhitespace)
            guard parts.count == 3, !parts[0].hasPrefix("#"),
                  Data(base64Encoded: String(parts[2])) != nil else { return nil }
            return SSHHostKey(type: String(parts[1]), encoded: String(parts[2]))
        }
        for kind in ["ssh-ed25519", "ecdsa-sha2-nistp256", "ecdsa-sha2-nistp384", "ecdsa-sha2-nistp521", "ssh-rsa"] {
            if let key = keys.first(where: { $0.type == kind }) { return key }
        }
        throw CommanderError.message("Server neposkytl podporovaný klíč SSH.")
    }
}

public enum RemotePath {
    public static func resolve(_ path: String, relativeTo base: String = "/") throws -> String {
        guard !path.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else {
            throw CommanderError.message("V cestě jsou nepodporované řídicí znaky.")
        }
        var components: [Substring] = path.hasPrefix("/") ? [] : base.split(separator: "/")
        for part in path.split(separator: "/") {
            switch part {
            case ".": continue
            case "..": if !components.isEmpty { components.removeLast() }
            default: components.append(part)
            }
        }
        return "/" + components.joined(separator: "/")
    }

    public static func parent(_ path: String) -> String {
        let parent = (path as NSString).deletingLastPathComponent
        return parent.isEmpty ? "/" : parent
    }

    public static func child(_ parent: String, _ name: String) throws -> String {
        guard !name.isEmpty, name != ".", name != "..", !name.contains("/") else {
            throw CommanderError.message("Neplatný název vzdálené položky.")
        }
        return try resolve(name, relativeTo: parent)
    }
}

public struct RemoteItem: Equatable, Sendable {
    public enum Kind: Sendable { case file, directory, link, other }
    public let name: String
    public let kind: Kind
    public let size: Int64
    public let modified: Date
    public let permissions: String
    public let owner: String?
    public let group: String?
    let canTraverse: Bool

    init(_ name: String, kind: Kind, size: Int64 = 0, modified: Date = .distantPast,
         permissions: String = "—", owner: String? = nil, group: String? = nil, canTraverse: Bool = true) {
        self.name = name
        self.kind = kind
        self.size = size
        self.modified = modified
        self.permissions = permissions
        self.owner = owner
        self.group = group
        self.canTraverse = canTraverse
    }

    func withKind(_ kind: Kind, canTraverse: Bool) -> Self {
        Self(name, kind: kind, size: size, modified: modified, permissions: permissions, owner: owner, group: group, canTraverse: canTraverse)
    }
}

protocol RemoteTransport {
    var removesOnlyEmptyDirectories: Bool { get }
    var writable: Bool { get }
    func canonicalPath(_ path: String) throws -> String
    func list(_ path: String) throws -> [RemoteItem]
    func download(_ path: String, to local: URL) throws
    func upload(_ local: URL, to path: String) throws
    func makeDirectory(_ path: String) throws
    func remove(_ path: String, directory: Bool) throws
    func rename(_ source: String, to target: String) throws
}

extension RemoteTransport {
    var removesOnlyEmptyDirectories: Bool { true }
    var writable: Bool { true }
    func canonicalPath(_ path: String) throws -> String { try RemotePath.resolve(path) }
}

public struct RemoteSession: Sendable {
    private enum Endpoint: Sendable {
        case android(AndroidDevice, URL)
        case provider(ExternalFileProvider)
        case archive(ArchiveTransport)
    }
    public let profile: ServerProfile
    private let password: String
    private let endpoint: Endpoint?
    public init(profile: ServerProfile, password: String) {
        self.profile = profile
        self.password = password
        self.endpoint = nil
    }

    public init(android device: AndroidDevice, adb: URL) {
        var profile = ServerProfile()
        profile.transport = .android
        profile.name = device.name
        profile.host = device.id
        profile.port = 0
        self.profile = profile
        self.password = ""
        self.endpoint = .android(device, adb)
    }

    public init(provider: ExternalFileProvider) {
        var profile = ServerProfile()
        profile.transport = .provider
        profile.name = provider.name
        profile.host = provider.name
        profile.port = 0
        self.profile = profile
        self.password = ""
        self.endpoint = .provider(provider)
    }

    /// Reads the whole table of contents, so call it off the main thread.
    public init(archive: URL, password: String? = nil, maximumBytes: Int64? = nil) throws {
        self.init(archive: try ArchiveTransport(archive: archive, password: password, maximumBytes: maximumBytes))
    }

    private init(archive transport: ArchiveTransport) {
        var profile = ServerProfile()
        profile.transport = .archive
        profile.name = transport.archive.lastPathComponent
        profile.host = transport.archive.path
        profile.port = 0
        self.profile = profile
        self.password = ""
        self.endpoint = .archive(transport)
    }

    var archive: ArchiveTransport? {
        if case .archive(let transport) = endpoint { return transport }
        return nil
    }
    public var archiveURL: URL? { archive?.archive }
    public var needsArchivePassword: Bool { archive.map { $0.hasEncryptedMembers && $0.password == nil } ?? false }

    public func unlocked(with password: String) throws -> Self {
        guard let archive else { return self }
        return Self(archive: try archive.unlocked(with: password))
    }

    public var isReadOnly: Bool { profile.transport == .provider || profile.transport == .archive }

    func usesSameStorage(as other: Self) -> Bool {
        switch (endpoint, other.endpoint) {
        case (.android(let a, _), .android(let b, _)): a.id == b.id
        case (.provider(let a), .provider(let b)): a.executable == b.executable
        case (.archive(let a), .archive(let b)): a.archive == b.archive
        case (nil, nil):
            profile.transport == other.profile.transport && profile.host.lowercased() == other.profile.host.lowercased() &&
                profile.port == other.profile.port && profile.username == other.profile.username &&
                (profile.webDAVBasePath ?? "/") == (other.profile.webDAVBasePath ?? "/") &&
                profile.hostKey == other.profile.hostKey && password == other.password
        default: false
        }
    }
    public func url(_ path: String) -> URL {
        var components = URLComponents()
        components.scheme = "commander-remote"
        components.host = profile.id.uuidString.lowercased()
        components.path = path.isEmpty ? "/" : path
        return components.url!
    }

    public func list(_ path: String) throws -> [RemoteItem] {
        try withTransport { try $0.list(path) }
    }

    func withTransport<T>(_ work: (any RemoteTransport) throws -> T) throws -> T {
        if let endpoint {
            switch endpoint {
            case .android(let device, let adb): return try work(AndroidTransport(adb: adb, device: device))
            case .provider(let provider): return try work(provider)
            case .archive(let archive): return try work(archive)
            }
        }
        try profile.validate()
        guard ServerProfile.validCredential(password) else {
            throw CommanderError.message("Heslo obsahuje nepodporované řídicí znaky nebo je příliš dlouhé.")
        }
        switch profile.transport {
        case .sftp: return try work(SFTPTransport(profile: profile, password: password))
        case .ftp, .ftps: return try work(FTPTransport(profile: profile, password: password))
        case .webDAV, .webDAVHTTP: return try work(WebDAVTransport(profile: profile, password: password))
        case .android, .provider, .archive: throw CommanderError.message("Zdroj vyžaduje samostatné připojení.")
        }
    }
}

enum RemoteProcess {
    static func privateDirectory() throws -> URL {
        // A short path leaves room for Unix socket names on Darwin.
        let directory = URL(fileURLWithPath: "/tmp", isDirectory: true)
            .appendingPathComponent("mc-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
                                                 attributes: [.posixPermissions: 0o700])
        return directory
    }

    static func run(_ executable: String, _ arguments: [String], input: Data? = nil, maximumOutputBytes: Int? = nil) throws -> Data {
        try Task.checkCancellation()
        let directory = try privateDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let output = directory.appendingPathComponent("output")
        let errors = directory.appendingPathComponent("errors")
        try Data().write(to: output)
        try Data().write(to: errors)
        let outHandle = try FileHandle(forWritingTo: output)
        let errHandle = try FileHandle(forWritingTo: errors)
        defer { try? outHandle.close(); try? errHandle.close() }
        let pipe = Pipe()
        _ = fcntl(pipe.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.standardOutput = outHandle
        process.standardError = errHandle
        process.standardInput = input == nil ? FileHandle.nullDevice : pipe
        try process.run()
        if let input {
            defer { try? pipe.fileHandleForWriting.close() }
            do { try pipe.fileHandleForWriting.write(contentsOf: input) }
            catch { if process.isRunning { process.terminate() }; process.waitUntilExit(); throw error }
        }
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            let reader = try FileHandle(forReadingFrom: errors)
            defer { try? reader.close() }
            let bytes = try reader.read(upToCount: 8192) ?? Data()
            throw CommandFailure(status: process.terminationStatus, details: String(decoding: bytes, as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines))
        }
        if let maximumOutputBytes {
            let reader = try FileHandle(forReadingFrom: output)
            defer { try? reader.close() }
            guard let data = try RegularFile.readToLimit(reader, limit: maximumOutputBytes) else {
                throw CommanderError.message("Výstup poskytovatele je příliš velký.")
            }
            return data
        }
        return try Data(contentsOf: output)
    }

    struct CommandFailure: LocalizedError {
        let status: Int32
        let details: String
        var errorDescription: String? { details.isEmpty ? "Připojení selhalo (\(status))." : details }
    }
}
