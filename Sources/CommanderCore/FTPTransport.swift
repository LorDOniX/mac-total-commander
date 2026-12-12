import Foundation

struct FTPTransport: RemoteTransport {
    let profile: ServerProfile
    let password: String

    func list(_ path: String) throws -> [RemoteItem] {
        do {
            let listing = try run(path, directory: true, options: ["--request", "MLSD"])
            let entries = try Self.machineListing(listing)
            guard entries.contains(where: { $0.kind == .directory }) else { return entries }
            // Some servers report a link to a folder as type=dir in MLSD.
            let types = (try? Self.unixListing(run(path, directory: true, options: []))) ?? []
            let byName = Dictionary(grouping: types, by: \.name)
            return entries.map { item in
                guard item.kind == .directory else { return item }
                let kind = byName[item.name]?.first?.kind
                return item.withKind(kind == .link ? .link : .directory, canTraverse: kind == .directory)
            }
        } catch let error as RemoteProcess.CommandFailure where error.status == 19 || error.status == 21 {
            return try Self.unixListing(run(path, directory: true, options: []))
        }
    }

    func download(_ path: String, to local: URL) throws {
        _ = try run(path, options: ["--output", local.path])
    }

    func upload(_ local: URL, to path: String) throws {
        _ = try run(path, options: ["--upload-file", local.path, "--output", "/dev/null"])
    }

    func makeDirectory(_ path: String) throws { try commands(["MKD " + path]) }
    func remove(_ path: String, directory: Bool) throws { try commands([(directory ? "RMD " : "DELE ") + path]) }
    func rename(_ source: String, to target: String) throws { try commands(["RNFR " + source, "RNTO " + target]) }

    private func commands(_ commands: [String]) throws {
        guard commands.allSatisfy({ !$0.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) }) else {
            throw CommanderError.message("Příkaz FTP obsahuje nepovolený znak.")
        }
        _ = try run("/", directory: true, options: ["--head"] + commands.flatMap { ["--quote", $0] })
    }

    private func run(_ path: String, directory: Bool = false, options: [String]) throws -> Data {
        var components = URLComponents()
        components.scheme = "ftp"
        components.host = profile.host.contains(":") ? "[" + profile.host + "]" : profile.host
        components.port = profile.port
        let path = try RemotePath.resolve(path)
        components.path = "/" + path + (directory && path != "/" ? "/" : "")
        guard let url = components.url else { throw CommanderError.message("Neplatná adresa FTP serveru.") }
        let credentials = "\(profile.username):\(password)".replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let config = Data("user = \"\(credentials)\"\n".utf8)
        return try RemoteProcess.run("/usr/bin/curl", [
            "--disable", "--silent", "--show-error", "--globoff", "--noproxy", "*", "--connect-timeout", "8",
            "--speed-limit", "1", "--speed-time", "25", "--ftp-skip-pasv-ip", "--config", "-", "--url", url.absoluteString
        ] + (profile.transport == .ftps ? ["--ssl-reqd"] : []) + options, input: config)
    }

    static func machineListing(_ data: Data) throws -> [RemoteItem] {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyyMMddHHmmss"
        return try lines(data).compactMap { line in
            guard let separator = line.firstIndex(of: " ") else { throw unreadableListing }
            let name = String(line[line.index(after: separator)...])
            let facts = line[..<separator].split(separator: ";").reduce(into: [String: String]()) { result, fact in
                let field = fact.split(separator: "=", maxSplits: 1)
                if field.count == 2 { result[field[0].lowercased()] = String(field[1]) }
            }
            guard let type = facts["type"]?.lowercased() else { throw unreadableListing }
            if type == "cdir" || type == "pdir" || name == "." || name == ".." { return nil }
            _ = try RemotePath.child("/", name)
            let kind: RemoteItem.Kind = if type == "dir" { .directory } else if type == "file" { .file }
                else if type.contains("slink") { .link } else { .other }
            let date = facts["modify"].flatMap { formatter.date(from: String($0.prefix(14))) } ?? .distantPast
            return RemoteItem(name, kind: kind, size: facts["size"].flatMap(Int64.init) ?? 0, modified: date,
                              owner: facts["unix.ownername"] ?? facts["unix.owner"],
                              group: facts["unix.groupname"] ?? facts["unix.group"])
        }
    }

    static func unixListing(_ data: Data) throws -> [RemoteItem] {
        // Unix LIST carries no timezone and its date format varies. Use MLSD when available.
        let expression = try NSRegularExpression(pattern: #"^([dlsbcp-][rwxStTs-]{9})[+@.]?\s+\d+\s+(\S+)\s+(\S+)\s+(\d+)\s+\S+\s+\S+\s+\S+ (.+)$"#)
        return try lines(data).compactMap { line in
            if line.hasPrefix("total ") { return nil }
            guard let match = expression.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
                  let modeRange = Range(match.range(at: 1), in: line),
                  let ownerRange = Range(match.range(at: 2), in: line),
                  let groupRange = Range(match.range(at: 3), in: line),
                  let sizeRange = Range(match.range(at: 4), in: line),
                  let nameRange = Range(match.range(at: 5), in: line) else { throw unreadableListing }
            let mode = line[modeRange]
            let kind: RemoteItem.Kind = switch mode.first {
            case "d": .directory
            case "l": .link
            case "-": .file
            default: .other
            }
            var name = String(line[nameRange])
            if kind == .link, let arrow = name.range(of: " -> ") { name = String(name[..<arrow.lowerBound]) }
            if name == "." || name == ".." { return nil }
            _ = try RemotePath.child("/", name)
            return RemoteItem(name, kind: kind, size: Int64(line[sizeRange]) ?? 0, permissions: String(mode.prefix(4)),
                              owner: String(line[ownerRange]), group: String(line[groupRange]))
        }
    }

    private static func lines(_ data: Data) throws -> [String] {
        guard let text = String(data: data, encoding: .utf8) else { throw unreadableListing }
        return text.split(whereSeparator: \.isNewline).map(String.init)
    }

    private static var unreadableListing: CommanderError { .message("Server neposkytl čitelný seznam FTP ve formátu MLSD nebo Unix LIST.") }
}
