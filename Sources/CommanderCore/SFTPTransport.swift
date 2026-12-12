import Darwin
import Foundation

/// SFTP v3 framing over the system OpenSSH subsystem. Paths travel as strings in packets.
final class SFTPTransport: RemoteTransport {
    private let process = Process()
    private let input = Pipe()
    private let output = Pipe()
    private let workspace: URL
    private let errorPath: URL
    private var nextID: UInt32 = 0

    init(profile: ServerProfile, password: String) throws {
        guard let key = profile.hostKey else { throw CommanderError.message("Nejdřív ověřte otisk klíče serveru SFTP.") }
        workspace = try RemoteProcess.privateDirectory()
        errorPath = workspace.appendingPathComponent("ssh.log")
        do {
            let known = workspace.appendingPathComponent("known_hosts")
            try Data("commander \(key.type) \(key.encoded)\n".utf8).write(to: known)
            try Data().write(to: errorPath)
            let prompt = try PasswordPrompt(password: password, in: workspace)
            defer { prompt.close() }
            let errors = try FileHandle(forWritingTo: errorPath)
            defer { try? errors.close() }
            process.executableURL = URL(fileURLWithPath: "/usr/bin/ssh")
            process.arguments = [
                "-F", "/dev/null", "-T", "-s", "-oStrictHostKeyChecking=yes", "-oHostKeyAlias=commander",
                "-oUserKnownHostsFile=\(known.path)", "-oGlobalKnownHostsFile=/dev/null", "-oUpdateHostKeys=no",
                "-oConnectTimeout=8", "-oServerAliveInterval=8", "-oServerAliveCountMax=2",
                "-oForwardAgent=no", "-oClearAllForwardings=yes", "-oNumberOfPasswordPrompts=1",
                "-oPreferredAuthentications=\(password.isEmpty ? "publickey" : "password,keyboard-interactive")",
                "-p", String(profile.port), "-l", profile.username, profile.host, "sftp"
            ]
            var environment = ProcessInfo.processInfo.environment
            environment["SSH_ASKPASS"] = prompt.helper.path
            environment["SSH_ASKPASS_REQUIRE"] = "force"
            environment["MAC_COMMANDER_AUTH_SOCKET"] = prompt.socketPath
            process.environment = environment
            process.standardInput = input
            process.standardOutput = output
            process.standardError = errors
            _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
            try process.run()
            var hello = Packet(1)
            hello.append(UInt32(3))
            try send(hello)
            var reply = try receive()
            guard try reply.byte() == 2, try reply.uint32() == 3 else {
                throw CommanderError.message("Server nepodporuje SFTP verze 3.")
            }
        } catch {
            let detail = failureDetail()
            stop()
            if !detail.isEmpty { throw CommanderError.message(detail) }
            throw error
        }
    }

    deinit { stop() }

    func list(_ path: String) throws -> [RemoteItem] {
        let handle = try openHandle(11, path: path)
        defer { try? close(handle) }
        var entries: [RemoteItem] = []
        while true {
            var response = try request(12) { $0.append(handle) }
            if response.type == 101 {
                let status = try response.packet.uint32()
                if status == 1 { return entries }
                throw try statusError(status, packet: &response.packet)
            }
            guard response.type == 104 else { throw malformed }
            let count = try response.packet.uint32()
            guard count <= 65_536 else { throw malformed }
            for _ in 0..<count {
                let name = try response.packet.text()
                let description = try response.packet.text()
                let item = try parseItem(name, description: description, packet: &response.packet)
                if name != "." && name != ".." {
                    _ = try RemotePath.child(path, name)
                    entries.append(item)
                }
            }
        }
    }

    func download(_ path: String, to local: URL) throws {
        let handle = try openHandle(3, path: path, flags: 1)
        var closed = false
        defer { if !closed { try? close(handle) } }
        let output = try FileHandle(forWritingTo: local)
        defer { try? output.close() }
        var offset: UInt64 = 0
        while true {
            var response = try request(5) {
                $0.append(handle)
                $0.append(offset)
                $0.append(UInt32(32_768))
            }
            if response.type == 101 {
                let status = try response.packet.uint32()
                if status == 1 { break }
                throw try statusError(status, packet: &response.packet)
            }
            guard response.type == 103 else { throw malformed }
            let data = try response.packet.blob()
            guard !data.isEmpty, data.count <= 32_768 else { throw malformed }
            try output.write(contentsOf: data)
            offset += UInt64(data.count)
        }
        try close(handle)
        closed = true
    }

    func upload(_ local: URL, to path: String) throws {
        let input = try FileHandle(forReadingFrom: local)
        defer { try? input.close() }
        // WRITE | CREAT | EXCL: a temporary name must be new.
        let handle = try openHandle(3, path: path, flags: 2 | 8 | 32)
        var closed = false
        defer { if !closed { try? close(handle) } }
        var offset: UInt64 = 0
        while let data = try input.read(upToCount: 32_768), !data.isEmpty {
            try expectSuccess(6) { $0.append(handle); $0.append(offset); $0.append(data) }
            offset += UInt64(data.count)
        }
        try close(handle)
        closed = true
    }

    func makeDirectory(_ path: String) throws { try expectSuccess(14) { $0.append(path); $0.append(UInt32(0)) } }
    func remove(_ path: String, directory: Bool) throws { try expectSuccess(directory ? 15 : 13) { $0.append(path) } }
    func rename(_ source: String, to target: String) throws { try expectSuccess(18) { $0.append(source); $0.append(target) } }

    private func openHandle(_ type: UInt8, path: String, flags: UInt32? = nil) throws -> Data {
        var response = try request(type) { packet in
            packet.append(path)
            if let flags { packet.append(flags); packet.append(UInt32(0)) }
        }
        if response.type == 101 { throw try statusError(response.packet.uint32(), packet: &response.packet) }
        guard response.type == 102 else { throw malformed }
        return try response.packet.blob()
    }

    private func close(_ handle: Data) throws { try expectSuccess(4) { $0.append(handle) } }

    private func expectSuccess(_ type: UInt8, body: (inout Packet) -> Void) throws {
        var response = try request(type, body: body)
        guard response.type == 101 else { throw malformed }
        let status = try response.packet.uint32()
        if status != 0 { throw try statusError(status, packet: &response.packet) }
    }

    private func request(_ type: UInt8, body: (inout Packet) -> Void) throws -> (type: UInt8, packet: Packet) {
        try Task.checkCancellation()
        nextID &+= 1
        var packet = Packet(type)
        packet.append(nextID)
        body(&packet)
        try send(packet)
        var reply = try receive()
        let type = try reply.byte()
        guard try reply.uint32() == nextID else { throw malformed }
        return (type, reply)
    }

    private func send(_ packet: Packet) throws {
        var size = UInt32(packet.data.count).bigEndian
        var data = withUnsafeBytes(of: &size) { Data($0) }
        data.append(packet.data)
        try input.fileHandleForWriting.write(contentsOf: data)
    }

    private func receive() throws -> Packet {
        let descriptor = output.fileHandleForReading.fileDescriptor
        let deadline = ContinuousClock.now.advanced(by: .seconds(25))
        func read(_ count: Int) throws -> Data {
            var data = Data()
            while data.count < count {
                try Task.checkCancellation()
                guard ContinuousClock.now < deadline else { throw CommanderError.message("Server SFTP neodpověděl včas.") }
                var connection = pollfd(fd: descriptor, events: Int16(POLLIN), revents: 0)
                let ready = poll(&connection, 1, 200)
                if ready == 0 || (ready < 0 && errno == EINTR) { continue }
                guard ready > 0 else { throw malformed }
                var buffer = [UInt8](repeating: 0, count: min(32768, count - data.count))
                let received = buffer.withUnsafeMutableBytes { Darwin.read(descriptor, $0.baseAddress, $0.count) }
                if received < 0 && errno == EINTR { continue }
                guard received > 0 else {
                    let detail = failureDetail()
                    throw CommanderError.message(detail.isEmpty ? "Spojení SFTP bylo ukončeno." : detail)
                }
                data.append(contentsOf: buffer.prefix(received))
            }
            return data
        }
        var header = Packet(data: try read(4))
        let count = try header.uint32()
        guard count > 0 && count <= 1_048_576 else { throw malformed }
        return Packet(data: try read(Int(count)))
    }

    private func parseItem(_ name: String, description: String, packet: inout Packet) throws -> RemoteItem {
        let flags = try packet.uint32()
        let size = flags & 1 != 0 ? Int64(clamping: try packet.uint64()) : 0
        let owner = flags & 2 != 0 ? String(try packet.uint32()) : nil
        let group = flags & 2 != 0 ? String(try packet.uint32()) : nil
        let mode = flags & 4 != 0 ? try packet.uint32() : 0
        var date = Date.distantPast
        if flags & 8 != 0 {
            _ = try packet.uint32()
            date = Date(timeIntervalSince1970: TimeInterval(try packet.uint32()))
        }
        if flags & 0x80000000 != 0 {
            let count = try packet.uint32()
            guard count <= 256 else { throw malformed }
            for _ in 0..<count { _ = try packet.blob(); _ = try packet.blob() }
        }
        let kind: RemoteItem.Kind = switch mode & 0o170000 {
        case 0o040000: .directory
        case 0o120000: .link
        case 0o100000: .file
        case 0: description.first == "d" ? .directory : description.first == "l" ? .link : .file
        default: .other
        }
        let permissions = String(description.prefix(4))
        return RemoteItem(name, kind: kind, size: size, modified: date, permissions: permissions.isEmpty ? "—" : permissions,
                          owner: owner, group: group)
    }

    private var malformed: CommanderError { .message("Server odeslal neplatnou odpověď SFTP.") }

    private func statusError(_ code: UInt32, packet: inout Packet) throws -> CommanderError {
        let text = (try? packet.text()) ?? ""
        return .message(text.isEmpty ? "Operace SFTP selhala (\(code))." : "SFTP (\(code)): \(text)")
    }

    private func failureDetail() -> String {
        guard let handle = try? FileHandle(forReadingFrom: errorPath) else { return "" }
        defer { try? handle.close() }
        let data = (try? handle.read(upToCount: 8192)) ?? Data()
        return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func stop() {
        try? input.fileHandleForWriting.close()
        if process.isRunning { process.terminate(); process.waitUntilExit() }
        try? FileManager.default.removeItem(at: workspace)
    }
}

private struct Packet {
    var data: Data
    private var position = 0
    init(_ type: UInt8) { data = Data([type]) }
    init(data: Data) { self.data = data }

    mutating func append(_ value: UInt32) { withUnsafeBytes(of: value.bigEndian) { data.append(contentsOf: $0) } }
    mutating func append(_ value: UInt64) { withUnsafeBytes(of: value.bigEndian) { data.append(contentsOf: $0) } }
    mutating func append(_ value: String) { append(Data(value.utf8)) }
    mutating func append(_ value: Data) { append(UInt32(value.count)); data.append(value) }

    mutating func byte() throws -> UInt8 { try bytes(1).first! }
    mutating func uint32() throws -> UInt32 { try bytes(4).reduce(0) { ($0 << 8) | UInt32($1) } }
    mutating func uint64() throws -> UInt64 { try bytes(8).reduce(0) { ($0 << 8) | UInt64($1) } }
    mutating func blob() throws -> Data { let count = try uint32(); return try bytes(Int(count)) }
    mutating func text() throws -> String {
        guard let string = String(data: try blob(), encoding: .utf8) else {
            throw CommanderError.message("Server nepoužívá názvy v UTF-8.")
        }
        return string
    }

    private mutating func bytes(_ count: Int) throws -> Data {
        guard count <= data.count - position else { throw CommanderError.message("Odpověď SFTP je neúplná.") }
        defer { position += count }
        return data.subdata(in: position..<(position + count))
    }
}

/// The askpass process retrieves the password from a socket in an owner-only directory.
private struct PasswordPrompt {
    let helper: URL
    let socketPath: String
    private let source: any DispatchSourceRead

    init(password: String, in directory: URL) throws {
        helper = directory.appendingPathComponent("askpass")
        socketPath = directory.appendingPathComponent("auth.sock").path
        // Askpass inherits SSH's stdin. The helper must leave the SFTP stream untouched.
        let script = #"#!/bin/sh"# + "\n" + #"exec /usr/bin/nc -d -U -w 3 "$MAC_COMMANDER_AUTH_SOCKET""# + "\n"
        try Data(script.utf8).write(to: helper)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: helper.path)
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw CommanderError.message("Nelze otevřít místní kanál pro heslo SFTP.") }
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let characters = Array(socketPath.utf8CString)
        let copied = withUnsafeMutableBytes(of: &address.sun_path) { buffer -> Bool in
            guard characters.count <= buffer.count else { return false }
            characters.withUnsafeBytes { buffer.copyBytes(from: $0) }
            return true
        }
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard copied, bound == 0, listen(fd, 1) == 0 else {
            Darwin.close(fd)
            throw CommanderError.message("Nelze připravit místní kanál pro heslo SFTP.")
        }
        _ = fcntl(fd, F_SETFL, O_NONBLOCK)
        let message = Data((password + "\n").utf8)
        let reader = DispatchSource.makeReadSource(fileDescriptor: fd, queue: DispatchQueue.global(qos: .userInitiated))
        reader.setEventHandler {
            let client = accept(fd, nil, nil)
            guard client >= 0 else { return }
            defer { Darwin.close(client) }
            _ = fcntl(client, F_SETNOSIGPIPE, 1)
            _ = message.withUnsafeBytes { Darwin.write(client, $0.baseAddress, $0.count) }
        }
        reader.setCancelHandler { Darwin.close(fd) }
        source = reader
        reader.resume()
    }

    func close() { source.cancel() }
}
