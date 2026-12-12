import Foundation

struct WebDAVTransport: RemoteTransport {
    let profile: ServerProfile
    let password: String
    var removesOnlyEmptyDirectories: Bool { false }

    private static let propfind = """
        <?xml version="1.0" encoding="UTF-8"?>
        <propfind xmlns="DAV:"><prop><resourcetype/><getcontentlength/><getlastmodified/></prop></propfind>
        """

    func list(_ path: String) throws -> [RemoteItem] {
        let url = try address(path, collection: true)
        let tmp = try RemoteProcess.privateDirectory()
        defer { try? FileManager.default.removeItem(at: tmp) }
        let xml = tmp.appendingPathComponent("properties.xml")
        try request("PROPFIND", at: url, status: [207], output: xml,
                    options: ["--header", "Depth: 1", "--header", "Content-Type: application/xml; charset=utf-8",
                              "--data-binary", Self.propfind, "--max-filesize", "8388608"])
        guard try xml.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0 <= 8_388_608 else {
            throw CommanderError.message("Výpis WebDAV překračuje 8 MiB.")
        }
        return try Self.entries(Data(contentsOf: xml), at: url)
    }

    func download(_ path: String, to local: URL) throws {
        try request("GET", at: address(path), status: [200], output: local)
    }

    func upload(_ local: URL, to path: String) throws {
        try request("PUT", at: address(path), status: [200, 201, 204],
                    options: ["--header", "If-None-Match: *", "--upload-file", local.path])
    }

    func makeDirectory(_ path: String) throws {
        try request("MKCOL", at: address(path, collection: true), status: [201])
    }

    func remove(_ path: String, directory: Bool) throws {
        if directory, try !list(path).isEmpty { throw CommanderError.message("Složka WebDAV už není prázdná.") }
        try request("DELETE", at: address(path, collection: directory), status: [200, 204])
    }

    func rename(_ source: String, to target: String) throws {
        let name = (source as NSString).lastPathComponent
        let directory = try list(RemotePath.parent(source)).first { $0.name == name }?.kind == .directory
        let destination = try address(target, collection: directory)
        try request("MOVE", at: address(source, collection: directory), status: [201, 204],
                    options: ["--header", "Destination: \(destination.absoluteString)", "--header", "Overwrite: F"])
    }

    private func address(_ path: String, collection: Bool = false) throws -> URL {
        let mount = try RemotePath.resolve(profile.webDAVBasePath ?? "/")
        let path = try RemotePath.resolve(path)
        let joined = (mount == "/" ? "" : mount) + path
        var url = URLComponents()
        url.scheme = profile.transport == .webDAVHTTP ? "http" : "https"
        url.host = profile.host.contains(":") ? "[" + profile.host + "]" : profile.host
        url.port = profile.port
        url.path = joined + (collection && !joined.hasSuffix("/") ? "/" : "")
        guard let result = url.url else { throw CommanderError.message("Neplatná adresa WebDAV.") }
        return result
    }

    private func request(_ method: String, at url: URL, status: Set<Int>, output: URL? = nil, options: [String] = []) throws {
        let user = "\(profile.username):\(password)".replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let config = profile.username.isEmpty ? nil : Data("user = \"\(user)\"\n".utf8)
        let arguments = ["--disable", "--silent", "--show-error", "--globoff", "--noproxy", "*", "--proto", "=https,http",
                         "--connect-timeout", "8", "--speed-limit", "1", "--speed-time", "25", "--request", method,
                         "--write-out", "%{http_code}", "--output", output?.path ?? "/dev/null", "--url", url.absoluteString]
        let reply = try RemoteProcess.run("/usr/bin/curl", arguments + (config == nil ? [] : ["--config", "-", "--anyauth"]) + options,
                                          input: config)
        guard let code = Int(String(decoding: reply, as: UTF8.self)), status.contains(code) else {
            let code = Int(String(decoding: reply, as: UTF8.self)) ?? 0
            let detail = code == 412 ? " Cíl už existuje." : (code == 207 ? " Server ohlásil částečný výsledek." : "")
            throw CommanderError.message("WebDAV \(method): HTTP \(code).\(detail)")
        }
    }

    static func entries(_ data: Data, at collection: URL) throws -> [RemoteItem] {
        let delegate = DAVListing()
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = true
        parser.shouldResolveExternalEntities = false
        parser.delegate = delegate
        guard parser.parse(), delegate.valid, let container = components(of: collection) else {
            throw CommanderError.message("Neplatný výpis WebDAV.")
        }
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        var seen = Set<Data>()
        var foundCollection = false
        var result: [RemoteItem] = []
        for row in delegate.rows {
            guard let reference = URL(string: row.href), row.href.hasPrefix("/") || reference.scheme != nil,
                  let resolved = URL(string: row.href, relativeTo: collection)?.absoluteURL,
                  resolved.host?.lowercased() == collection.host?.lowercased(), resolved.scheme == collection.scheme,
                  port(resolved) == port(collection), resolved.user == nil, resolved.password == nil, resolved.query == nil,
                  resolved.fragment == nil, let path = components(of: resolved), path.starts(with: container) else {
                throw CommanderError.message("WebDAV výpis obsahuje cestu mimo otevřenou složku.")
            }
            if path.count == container.count {
                foundCollection = row.isCollection == true
                continue
            }
            guard path.count == container.count + 1, let name = path.last, let directory = row.isCollection,
                  seen.insert(Data(name.utf8)).inserted else { throw CommanderError.message("Nejednoznačná položka ve výpisu WebDAV.") }
            _ = try RemotePath.child("/", name)
            let kind: RemoteItem.Kind = directory ? .directory : .file
            result.append(RemoteItem(name, kind: kind, size: directory ? 0 : (row.bytes ?? -1),
                                     modified: row.modified.flatMap(format.date(from:)) ?? .distantPast))
        }
        guard foundCollection else { throw CommanderError.message("WebDAV nepotvrdil otevřenou kolekci.") }
        return result
    }

    private static func port(_ url: URL) -> Int { url.port ?? (url.scheme == "https" ? 443 : 80) }

    private static func components(of url: URL) -> [String]? {
        guard let encoded = URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedPath else { return nil }
        var segments: [String] = []
        for segment in encoded.split(separator: "/") {
            guard let value = segment.removingPercentEncoding, value != ".", value != "..", !value.contains("/"),
                  !value.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else { return nil }
            segments.append(value)
        }
        return segments
    }
}

private final class DAVListing: NSObject, XMLParserDelegate {
    struct Response {
        var href = ""
        var isCollection: Bool?
        var bytes: Int64?
        var modified: String?
    }
    var rows: [Response] = []
    var valid = false
    private var stack: [String] = []
    private var text = ""
    private var response = Response()
    private var properties = Response()
    private var passed = false

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
                attributes: [String: String]) {
        stack.append(namespaceURI == "DAV:" ? name : "")
        text = ""
        if stack == ["multistatus", "response"] { response = Response() }
        if stack.suffix(2) == ["response", "propstat"] { properties = Response(); passed = false }
        if stack.suffix(3) == ["propstat", "prop", "resourcetype"] { properties.isCollection = false }
        if stack.suffix(3) == ["prop", "resourcetype", "collection"] { properties.isCollection = true }
        if stack.count > 64 { parser.abortParsing() }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        switch Array(stack.suffix(2)) {
        case ["response", "href"]: response.href = value
        case ["propstat", "status"]: passed = value.split(separator: " ").dropFirst().first == "200"
        case ["prop", "getcontentlength"]: properties.bytes = Int64(value).flatMap { $0 >= 0 ? $0 : nil }
        case ["prop", "getlastmodified"]: properties.modified = value
        case ["response", "propstat"] where passed:
            response.isCollection = properties.isCollection ?? response.isCollection
            response.bytes = properties.bytes ?? response.bytes
            response.modified = properties.modified ?? response.modified
        case ["multistatus", "response"]:
            rows.append(response)
            if rows.count > 100_001 { parser.abortParsing() }
        default: break
        }
        if stack == ["multistatus"] { valid = true }
        stack.removeLast()
        text = ""
    }

    func parser(_ parser: XMLParser, foundInternalEntityDeclarationWithName name: String, value: String?) { parser.abortParsing() }
    func parser(_ parser: XMLParser, foundExternalEntityDeclarationWithName name: String, publicID: String?, systemID: String?) { parser.abortParsing() }
}
