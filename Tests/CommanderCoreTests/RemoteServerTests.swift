import Foundation
import Testing
@testable import CommanderCore

struct RemoteServerTests {
    @Test func normalizesRemoteNavigationAndUsesASeparateURLScheme() throws {
        #expect(try RemotePath.resolve("../dav/./test #.txt", relativeTo: "/home/user") == "/home/dav/test #.txt")
        #expect(try RemotePath.resolve("../../..") == "/")
        #expect(RemotePath.parent("/one") == "/")
        #expect(throws: CommanderError.self) { try RemotePath.child("/home", "../test") }
        #expect(throws: CommanderError.self) { try RemotePath.child("/home", "foo\r\nDELE x") }
        let profile = ServerProfile()
        let session = RemoteSession(profile: profile, password: "example")
        let url = session.url("/něco #.txt")
        #expect(!url.isFileURL)
        #expect(url.path == "/něco #.txt")
        #expect(url.user == nil && url.password == nil)
    }

    @Test func profilesValidateEndpointWithoutSerializingPasswords() throws {
        var profile = ServerProfile()
        profile.host = "host.example"
        profile.username = "user"
        try profile.validate()
        let data = try JSONEncoder().encode(profile)
        #expect(!String(decoding: data, as: UTF8.self).lowercased().contains("password"))
        profile.host = "-oProxyCommand"
        #expect(throws: CommanderError.self) { try profile.validate() }
        #expect(!ServerProfile.validCredential("two\nlines"))
        #expect(ServerProfile.validCredential("české heslo \\ se \"znaky\""))
    }

    @Test func parsesMachineAndUnixListingsWithoutLosingSpaces() throws {
        let data = Data("type=cdir; .\r\ntype=dir; folder\r\ntype=file;size=12;modify=20261207112233.01;UNIX.ownername=me;UNIX.owner=501;UNIX.group=20;  název s mezerami.txt\r\n".utf8)
        let items = try FTPTransport.machineListing(data)
        #expect(items.map(\.name) == ["folder", " název s mezerami.txt"])
        #expect(items.map(\.kind) == [.directory, .file])
        #expect(items.last?.size == 12)
        #expect(items.last?.modified != .distantPast)
        #expect(items.first?.owner == nil)
        #expect(items.last?.owner == "me")
        #expect(items.last?.group == "20")
        let legacy = Data("lrwxrwxrwx 1 user staff 15 Dec  7 11:22 link name -> folder\n-rw-r--r-- 1 user staff 42 Dec  7 11:22 file name\n".utf8)
        let entries = try FTPTransport.unixListing(legacy)
        #expect(entries.map(\.name) == ["link name", "file name"])
        #expect(entries.map(\.kind) == [.link, .file])
        #expect(entries.first?.owner == "user")
        #expect(entries.first?.group == "staff")
    }

    @Test func sortsOwnershipNaturallyAndKeepsMissingValuesLast() throws {
        let session = RemoteSession(profile: ServerProfile(), password: "")
        let items: [RemoteItem] = [
            .init("unknown", kind: .file),
            .init("z", kind: .file, owner: "owner2", group: "20"),
            .init("a", kind: .file, owner: "owner10", group: "10"),
            .init("b", kind: .file, owner: "owner2", group: "20"),
            .init("folder", kind: .directory)
        ]
        let entries = try items.map { try FileEntry(session: session, directory: "/", item: $0) }
        #expect(DirectoryReader.sorted(entries, by: .owner, ascending: true).map(\.name) == ["folder", "b", "z", "a", "unknown"])
        #expect(DirectoryReader.sorted(entries, by: .group, ascending: false, foldersFirst: false).map(\.name) ==
                ["z", "b", "a", "unknown", "folder"])
    }
}
