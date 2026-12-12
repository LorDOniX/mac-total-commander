import Darwin
import Foundation
import NetFS

public enum SMBShare {
    public static func address(_ input: String) throws -> URL {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let slashPath = trimmed.hasPrefix("//") ? "smb:" + trimmed : trimmed
        let explicit = slashPath.contains("://") ? slashPath : "smb://" + slashPath
        guard !trimmed.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains),
              var parts = URLComponents(string: explicit), parts.scheme?.lowercased() == "smb",
              let host = parts.host, !host.isEmpty, parts.password == nil, parts.query == nil, parts.fragment == nil,
              parts.port.map({ (1...65535).contains($0) }) != false,
              parts.path.split(separator: "/").count == 1, parts.path != "/.", parts.path != "/.." else {
            throw CommanderError.message("Zadejte adresu sdílené složky ve tvaru smb://server/sdileni.")
        }
        parts.scheme = "smb"
        let share = parts.path.split(separator: "/")[0]
        guard share != ".", share != "..", !share.contains("\\"),
              !share.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains),
              let url = parts.url else { throw CommanderError.message("Neplatný název sdílení SMB.") }
        return url
    }

    public static func mount(_ url: URL) throws -> URL {
        let url = try address(url.absoluteString)
        let settings = NSMutableDictionary(dictionary: ["UIOption": "AllowUI"])
        var points: Unmanaged<CFArray>?
        let code = NetFSMountURLSync(url as CFURL, nil, nil, nil, settings as CFMutableDictionary, nil, &points)
        let values = points?.takeRetainedValue() as? [String] ?? []
        if code == 0 || code == EEXIST, let path = values.first, path.hasPrefix("/") {
            let mount = URL(fileURLWithPath: path, isDirectory: true)
            if isMountedShare(mount) { return mount }
        }
        throw CommanderError.message("Sdílení SMB nelze připojit (\(code)).")
    }

    public static func mounted() -> [URL] {
        (FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: nil, options: []) ?? [])
            .filter(isMountedShare)
    }

    public static func isMountedShare(_ url: URL) -> Bool {
        var information = statfs()
        guard url.isFileURL, statfs(url.path, &information) == 0 else { return false }
        let type = withUnsafeBytes(of: information.f_fstypename) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        let point = withUnsafeBytes(of: information.f_mntonname) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        return type == "smbfs" && URL(fileURLWithPath: point).path == url.path
    }
}
