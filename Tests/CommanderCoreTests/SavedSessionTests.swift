import Foundation
import Testing
@testable import CommanderCore

struct SavedSessionTests {
    @Test func originalSessionKeepsPathsAndActiveTabs() throws {
        let data = Data(#"{"left":["/Users/example","/Volumes/Disk"],"right":["/tmp"],"leftIndex":1,"rightIndex":0}"#.utf8)
        let session = try JSONDecoder().decode(SavedSession.self, from: data)
        #expect(session.left == ["/Users/example", "/Volumes/Disk"])
        #expect(session.right == ["/tmp"])
        #expect(session.leftIndex == 1)
        #expect(session.rightIndex == 0)
        #expect(session.leftViews == nil)
        #expect(session.rightViews == nil)
        #expect(session.activeLeft == nil)
    }

    @Test func roundTripPreservesIndependentViewsAndPins() throws {
        let session = SavedSession(
            left: ["/one", "/two"], right: ["/three"], leftIndex: 1, rightIndex: 0,
            leftViews: [TabPresentation(sort: .size, ascending: false, pinned: true), TabPresentation(iconView: true)],
            rightViews: [TabPresentation(sort: .modified, ascending: false, iconView: true, pinned: true)], activeLeft: false
        )
        let data = try JSONEncoder().encode(session)
        let restored = try JSONDecoder().decode(SavedSession.self, from: data)
        #expect(restored == session)
    }

    @Test func olderOrUnknownPresentationUsesSafeDefaults() throws {
        let decoder = JSONDecoder()
        #expect(try decoder.decode(TabPresentation.self, from: Data("{}".utf8)) == TabPresentation())
        let data = Data(#"{"sort":"future-sort-mode","ascending":false,"iconView":true}"#.utf8)
        let restored = try decoder.decode(TabPresentation.self, from: data)
        #expect(restored.sort == .name)
        #expect(restored.ascending == false)
        #expect(restored.iconView == true)
        #expect(restored.pinned == false)
    }
}
