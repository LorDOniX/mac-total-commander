import Foundation
import Testing
@testable import CommanderCore

struct SourceProviderTests {
    @Test func parsesWebDAVPropertiesAndRejectsEscapingPaths() throws {
        let url = try #require(URL(string: "https://example.test/dav/nested/"))
        let header = #"<d:multistatus xmlns:d="DAV:"><d:response><d:href>/dav/nested/</d:href><d:propstat><d:prop><d:resourcetype><d:collection/></d:resourcetype></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>"#
        let properties = #"<d:propstat><d:prop><d:resourcetype/><d:getcontentlength>12</d:getcontentlength><d:getlastmodified>Sat, 12 Dec 2026 10:00:00 GMT</d:getlastmodified></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat>"#
        func listing(_ href: String) -> Data {
            Data((header + "<d:response><d:href>" + href + "</d:href>" + properties + "</d:response></d:multistatus>").utf8)
        }
        let entries = try WebDAVTransport.entries(listing("/dav/nested/%C4%8Desk%C3%BD%20n%C3%A1zev.txt"), at: url)
        #expect(entries.map(\.name) == ["český název.txt"])
        #expect(entries.first?.size == 12)
        #expect(entries.first?.kind == .file)
        #expect(entries.first?.modified != .distantPast)
        for href in ["/dav/escape.txt", "/dav/nested/a%2Fb", "https://other.test/dav/nested/x", "/dav/nested/%2e%2e"] {
            #expect(throws: CommanderError.self) { try WebDAVTransport.entries(listing(href), at: url) }
        }
    }

    @Test func archiveSourceExposesImplicitDirectoriesAndFiltersHiddenChildren() throws {
        let archive = try ArchiveFileSource(members: [
            ArchiveMember(path: "folder/note.txt", isDirectory: false, size: 12, modified: nil),
            ArchiveMember(path: "folder/.hidden", isDirectory: false, size: 1, modified: nil)
        ])
        let root = try archive.entries(in: archive.root, showHidden: false)
        let folder = try #require(root.first)
        #expect(folder.name == "folder" && folder.isDirectory)
        #expect(try archive.entries(in: folder.url, showHidden: false).map(\.name) == ["note.txt"])
        #expect(try archive.entries(in: folder.url, showHidden: true).count == 2)
    }

    @Test func archiveSessionIsReadOnlyAndExtractsChosenMembers() throws {
        try FileOperationsTests().sandbox { root in
            let folder = root.appendingPathComponent("složka/inner", isDirectory: true)
            let target = root.appendingPathComponent("target")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: target, withIntermediateDirectories: false)
            try Data("one".utf8).write(to: folder.appendingPathComponent("one.txt"))
            let loose = root.appendingPathComponent("loose.txt")
            let other = root.appendingPathComponent("other.txt")
            for file in [loose, other] { try Data(file.lastPathComponent.utf8).write(to: file) }
            for format in [ArchiveFormat.zip, .sevenZip, .gzipTar] {
                let archive = root.appendingPathComponent("test." + format.fileExtension)
                try FileOperations.pack([folder.deletingLastPathComponent(), loose, other], to: archive, format: format)
                let session = try RemoteSession(archive: archive)
                #expect(session.isReadOnly && !session.needsArchivePassword && session.archiveURL == archive)
                #expect(Set(try session.list("/").map(\.name)) == ["složka", "loose.txt", "other.txt"])
                #expect(try session.list("/složka/inner").map(\.name) == ["one.txt"])
                #expect(throws: (any Error).self) { try session.list("/missing") }
                let chosen = ["/složka", "/loose.txt"].map { FileLocation.remote(session, $0) }
                #expect(throws: (any Error).self) { try RemoteFiles.transfer(chosen, to: .local(target), kind: .move, collision: .skip) }
                let report = try RemoteFiles.transfer(chosen, to: .local(target), kind: .copy, collision: .skip)
                #expect(report.completed.map(\.path) == ["/složka", "/loose.txt"] && report.failures.isEmpty)
                #expect(try String(contentsOf: target.appendingPathComponent("složka/inner/one.txt"), encoding: .utf8) == "one")
                #expect(Set(try FileManager.default.contentsOfDirectory(atPath: target.path)) == ["složka", "loose.txt"])
                try Data("mine".utf8).write(to: target.appendingPathComponent("loose.txt"))
                #expect(try RemoteFiles.transfer(chosen, to: .local(target), kind: .copy, collision: .skip).skipped.count == 2)
                #expect(try RemoteFiles.transfer(chosen, to: .local(target), kind: .copy, collision: .keepBoth).completed.count == 2)
                #expect(try String(contentsOf: target.appendingPathComponent("loose.txt"), encoding: .utf8) == "mine")
                #expect(try String(contentsOf: target.appendingPathComponent("loose (2).txt"), encoding: .utf8) == "loose.txt")
                let preview = try RemoteFiles.checkout(session, path: "/složka/inner/one.txt")
                defer { try? FileManager.default.removeItem(at: preview.localURL.deletingLastPathComponent()) }
                #expect(try String(contentsOf: preview.localURL, encoding: .utf8) == "one")
                for item in try FileManager.default.contentsOfDirectory(at: target, includingPropertiesForKeys: nil) {
                    try FileManager.default.removeItem(at: item)
                }
                try Data("changed".utf8).write(to: archive)
                #expect(throws: (any Error).self) { try session.list("/") }
            }
        }
    }

    @Test func protectedArchiveAsksForItsPassword() throws {
        try FileOperationsTests().sandbox { root in
            let file = root.appendingPathComponent("secret.txt")
            let target = root.appendingPathComponent("target")
            try Data("secret".utf8).write(to: file)
            try FileManager.default.createDirectory(at: target, withIntermediateDirectories: false)
            let archive = root.appendingPathComponent("protected.zip")
            try FileOperations.pack([file], to: archive, format: .zip, password: "klíč")
            let locked = try RemoteSession(archive: archive)
            #expect(locked.needsArchivePassword)
            #expect(try locked.list("/").map(\.name) == ["secret.txt"])
            #expect(throws: (any Error).self) {
                try RemoteFiles.transfer([.remote(locked, "/secret.txt")], to: .local(target), kind: .copy, collision: .skip)
            }
            #expect(try FileManager.default.contentsOfDirectory(atPath: target.path).isEmpty)
            let session = try locked.unlocked(with: "klíč")
            let report = try RemoteFiles.transfer([.remote(session, "/secret.txt")], to: .local(target), kind: .copy, collision: .skip)
            #expect(!session.needsArchivePassword && report.completed.count == 1)
            let preview = try RemoteFiles.checkout(session, path: "/secret.txt")
            defer { try? FileManager.default.removeItem(at: preview.localURL.deletingLastPathComponent()) }
            #expect(try String(contentsOf: preview.localURL, encoding: .utf8) == "secret")
        }
    }

    @Test func adbPreservesNamesAndReportsAuthorization() throws {
        let devices = AndroidDevice.parse(Data("List of devices attached\nABC\tdevice model:Pixel_8\nXYZ\tunauthorized\n".utf8))
        #expect(devices.map(\.authorized) == [true, false])
        #expect(devices.first?.name == "Pixel 8")
        let files = try AndroidTransport.parseListing(Data("český název.txt\0f\012 100\n\0link\0l\00 200\n\0".utf8))
        #expect(files.map(\.name) == ["český název.txt", "link"])
        #expect(files.map(\.size) == [12, 0])
        #expect(files.last?.kind == .link)
        #expect(AndroidTransport.escape("a' b") == "'a'\\'' b'")
    }

    @Test func loadsAndDownloadsFromVersionedReadOnlyProvider() throws {
        try FileOperationsTests().sandbox { root in
            let program = root.appendingPathComponent("provider")
            try """
            #!/bin/sh
            if [ "$1" = list ] && [ "$2" = / ]; then
                printf '%s' '{"version":1,"entries":[{"name":"from-provider.txt","directory":false,"bytes":13}]}'
            elif [ "$1" = download ] && [ "$2" = /from-provider.txt ]; then
                printf '%s' 'from-provider' > "$3"
            else
                exit 1
            fi
            """.write(to: program, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: program.path)
            let provider = try ExternalFileProvider(name: "Fixture", executable: program)
            let session = RemoteSession(provider: provider)
            let entries = try session.entries(in: session.url("/"), showHidden: true)
            #expect(session.isReadOnly)
            #expect(entries.map(\.name) == ["from-provider.txt"])
            let item = FileLocation.remote(session, "/from-provider.txt")
            let report = try RemoteFiles.transfer([item], to: .local(root), kind: .copy, collision: .fail)
            #expect(report.failures.isEmpty && report.completed.count == 1)
            #expect(try String(contentsOf: root.appendingPathComponent("from-provider.txt"), encoding: .utf8) == "from-provider")
            #expect(throws: CommanderError.self) {
                try RemoteFiles.transfer([item], to: .local(root), kind: .move, collision: .fail)
            }
        }
    }

    @Test func validatesSMBAddressBeforeSystemMount() throws {
        #expect(try SMBShare.address("server.example/Shared%20Files").absoluteString == "smb://server.example/Shared%20Files")
        for invalid in ["smb://server", "https://server/share", "smb://guest:pass@server/share", "smb://server/share/sub", "smb://server/.."] {
            #expect(throws: CommanderError.self) { try SMBShare.address(invalid) }
        }
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["COMMANDER_TEST_WEBDAV_PORT"] != nil))
    func webDAVTransfersAndEditsAgainstLocalFixture() throws {
        let port = try #require(ProcessInfo.processInfo.environment["COMMANDER_TEST_WEBDAV_PORT"].flatMap(Int.init))
        var profile = ServerProfile()
        profile.transport = .webDAVHTTP
        profile.host = "127.0.0.1"
        profile.port = port
        profile.username = "demo-user"
        profile.webDAVBasePath = "/shares/dav"
        let session = RemoteSession(profile: profile, password: "loopback-fixture-password")
        try FileOperationsTests().sandbox { root in
            let folder = "commander-test-" + UUID().uuidString
            let path = "/" + folder
            try RemoteFiles.create(session, in: "/", name: folder, folder: true)
            defer { _ = try? RemoteFiles.delete(session, paths: [path]) }
            let local = root.appendingPathComponent("žluťoučký data.txt")
            try Data("upload test".utf8).write(to: local)
            let uploaded = try RemoteFiles.transfer([.local(local)], to: .remote(session, path), kind: .copy, collision: .fail)
            #expect(uploaded.failures.isEmpty)
            let original = try RemotePath.child(path, local.lastPathComponent)
            try RemoteFiles.rename(session, path: original, to: "changed.txt")
            let changed = path + "/changed.txt"
            let edit = try RemoteFiles.checkout(session, path: changed)
            defer { try? FileManager.default.removeItem(at: edit.localURL.deletingLastPathComponent()) }
            try Data("edited content".utf8).write(to: edit.localURL)
            _ = try RemoteFiles.save(edit)
            let downloaded = try RemoteFiles.transfer([.remote(session, changed)], to: .local(root), kind: .copy, collision: .fail)
            #expect(downloaded.failures.isEmpty)
            #expect(try String(contentsOf: root.appendingPathComponent("changed.txt"), encoding: .utf8) == "edited content")
            let removed = try RemoteFiles.delete(session, paths: [changed])
            #expect(removed.failures.isEmpty)
            #expect(try session.list(path).isEmpty)
            let reuploaded = try RemoteFiles.transfer([.local(local)], to: .remote(session, path), kind: .copy, collision: .fail)
            #expect(reuploaded.failures.isEmpty)
            let moved = try RemoteFiles.transfer([.remote(session, path)], to: .local(root), kind: .move, collision: .fail)
            #expect(moved.failures.isEmpty && moved.completed.count == 1)
            #expect(try Data(contentsOf: root.appendingPathComponent(folder).appendingPathComponent(local.lastPathComponent)) ==
                    Data(contentsOf: local))
            #expect(try !session.list("/").contains { $0.name == folder })
        }
    }
}
