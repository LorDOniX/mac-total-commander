import Foundation
import Testing
@testable import MacCommander

@MainActor
struct ServerProfilesTests {
    @Test func passwordCanBeSavedUpdatedAndRemovedFromKeychain() throws {
        let id = UUID()
        defer { try? ServerProfiles.setPassword("", for: id) }
        #expect(try ServerProfiles.password(for: id).isEmpty)
        try ServerProfiles.setPassword("test password with \"quotes\"", for: id)
        #expect(try ServerProfiles.password(for: id) == "test password with \"quotes\"")
        try ServerProfiles.setPassword("new ú", for: id)
        #expect(try ServerProfiles.password(for: id) == "new ú")
        try ServerProfiles.setPassword("", for: id)
        #expect(try ServerProfiles.password(for: id).isEmpty)
    }
}
