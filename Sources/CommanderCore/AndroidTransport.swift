import Foundation

public struct AndroidDevice: Identifiable, Sendable {
    public let id: String
    public let state: String
    public let name: String
    public var authorized: Bool { state == "device" }

    public static func connected(using adb: URL) throws -> [Self] {
        guard RegularFile.validURL(adb), FileManager.default.isExecutableFile(atPath: adb.path) else {
            throw CommanderError.message("Vyberte soubor adb z Android SDK Platform Tools.")
        }
        return parse(try RemoteProcess.run(adb.path, ["devices", "-l"]))
    }

    static func parse(_ output: Data) -> [Self] {
        String(decoding: output, as: UTF8.self).split(whereSeparator: \.isNewline).compactMap { line in
            let columns = line.split(whereSeparator: \.isWhitespace)
            guard columns.count >= 2, !line.hasPrefix("List of devices"), !line.hasPrefix("*"),
                  !columns[0].hasPrefix("-") else { return nil }
            let model = columns.first { $0.hasPrefix("model:") }?.dropFirst("model:".count)
            return Self(id: String(columns[0]), state: String(columns[1]),
                        name: model?.replacingOccurrences(of: "_", with: " ") ?? String(columns[0]))
        }
    }
}

struct AndroidTransport: RemoteTransport {
    let adb: URL
    let device: AndroidDevice

    private static let checkPath = """
        root=$(realpath /sdcard) || exit 1
        checked() {
            path=$(realpath -- "$1") || return 1
            case "$path" in "$root"|"$root"/*) return 0;; *) return 1;; esac
        }
        """

    func list(_ path: String) throws -> [RemoteItem] {
        let script = Self.checkPath + """

        checked "$1" && test -d "$1" && test -r "$1" && test -x "$1" || exit 1
        for p in "$1"/* "$1"/.[!.]* "$1"/..?*; do
            if test -L "$p"; then kind=l
            elif test -d "$p"; then kind=d
            elif test -f "$p"; then kind=f
            elif test -e "$p"; then kind=x
            else continue
            fi
            printf '%s\\0%s\\0' "${p##*/}" "$kind"
            stat -c '%s %Y' -- "$p" || exit 1
            printf '\\0'
        done
        """
        return try Self.parseListing(shell(script, [physical(path)]))
    }

    static func parseListing(_ data: Data) throws -> [RemoteItem] {
        guard data.isEmpty || data.last == 0 else { throw CommanderError.message("Neúplný výpis Androidu.") }
        let fields = data.split(separator: 0, omittingEmptySubsequences: true)
        guard fields.count % 3 == 0 else { throw CommanderError.message("Neplatný výpis Androidu.") }
        return try stride(from: 0, to: fields.count, by: 3).map { offset in
            guard let name = String(bytes: fields[offset], encoding: .utf8) else {
                throw CommanderError.message("Nepodporovaný název na Androidu.")
            }
            _ = try RemotePath.child("/", name)
            let kind: RemoteItem.Kind = switch fields[offset + 1].first {
            case 100: .directory
            case 102: .file
            case 108: .link
            default: .other
            }
            let metadata = String(decoding: fields[offset + 2], as: UTF8.self).split(whereSeparator: \.isWhitespace)
            guard metadata.count == 2, let size = Int64(metadata[0]), size >= 0, let modified = TimeInterval(metadata[1]) else {
                throw CommanderError.message("Android neposkytl velikost nebo datum položky.")
            }
            return RemoteItem(name, kind: kind, size: size, modified: Date(timeIntervalSince1970: modified))
        }
    }

    func download(_ path: String, to local: URL) throws {
        let source = try physical(path)
        _ = try shell(Self.checkPath + "\nchecked \"$1\" && test -f \"$1\" && ! test -L \"$1\"", [source])
        _ = try call(["pull", source, local.path])
    }

    func upload(_ local: URL, to path: String) throws {
        let target = try physical(path)
        _ = try shell(Self.checkPath + "\nchecked \"$1\" && ! test -e \"$2\" && ! test -L \"$2\"", [RemotePath.parent(target), target])
        _ = try call(["push", local.path, target])
    }

    func makeDirectory(_ path: String) throws {
        let target = try physical(path)
        _ = try shell(Self.checkPath + "\nchecked \"$1\" && mkdir -- \"$2\"", [RemotePath.parent(target), target])
    }

    func remove(_ path: String, directory: Bool) throws {
        let target = try physical(path)
        guard target != "/sdcard" else { throw CommanderError.message("Kořen Androidu nelze smazat.") }
        let command = directory ? "rmdir" : "rm"
        _ = try shell(Self.checkPath + "\nchecked \"$1\" && \(command) -- \"$2\"", [RemotePath.parent(target), target])
    }

    func rename(_ source: String, to target: String) throws {
        let from = try physical(source)
        let to = try physical(target)
        guard from != "/sdcard", to != "/sdcard" else { throw CommanderError.message("Kořen Androidu nelze přesunout.") }
        _ = try shell(Self.checkPath + """

        checked "$1" && checked "$2" && ! test -e "$4" && ! test -L "$4" &&
        mv -nT -- "$3" "$4" && ! test -e "$3" && ! test -L "$3"
        """, [RemotePath.parent(from), RemotePath.parent(to), from, to])
    }

    func canonicalPath(_ path: String) throws -> String {
        String(decoding: try shell(Self.checkPath + "\nchecked \"$1\" && printf '%s' \"$path\"", [physical(path)]), as: UTF8.self)
    }

    static func escape(_ value: String) -> String { "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'" }

    private func shell(_ script: String, _ arguments: [String]) throws -> Data {
        let command = "sh -c " + ([script, "mac-commander"] + arguments).map(Self.escape).joined(separator: " ")
        return try call(["shell", "-T", command])
    }
    private func call(_ arguments: [String]) throws -> Data {
        guard device.authorized else { throw CommanderError.message("Android není autorizovaný.") }
        return try RemoteProcess.run(adb.path, ["-s", device.id] + arguments, maximumOutputBytes: 8_388_608)
    }
    private func physical(_ path: String) throws -> String {
        let path = try RemotePath.resolve(path)
        return path == "/" ? "/sdcard" : "/sdcard" + path
    }
}
