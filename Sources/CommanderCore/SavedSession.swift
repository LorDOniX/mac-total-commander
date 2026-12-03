import Foundation

public struct TabPresentation: Codable, Equatable, Sendable {
    public var sort: SortField
    public var ascending: Bool
    public var iconView: Bool
    public var pinned: Bool

    public init(sort: SortField = .name, ascending: Bool = true, iconView: Bool = false, pinned: Bool = false) {
        self.sort = sort
        self.ascending = ascending
        self.iconView = iconView
        self.pinned = pinned
    }

    private enum CodingKeys: String, CodingKey { case sort, ascending, iconView, pinned }
    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        sort = (try values.decodeIfPresent(String.self, forKey: .sort)).flatMap(SortField.init(rawValue:)) ?? .name
        ascending = try values.decodeIfPresent(Bool.self, forKey: .ascending) ?? true
        iconView = try values.decodeIfPresent(Bool.self, forKey: .iconView) ?? false
        pinned = try values.decodeIfPresent(Bool.self, forKey: .pinned) ?? false
    }
}

/// Keeps the original path arrays so sessions from the first release still open.
public struct SavedSession: Codable, Equatable, Sendable {
    public var left: [String]
    public var right: [String]
    public var leftIndex: Int
    public var rightIndex: Int
    public var leftViews: [TabPresentation]?
    public var rightViews: [TabPresentation]?
    public var activeLeft: Bool?

    public init(left: [String], right: [String], leftIndex: Int, rightIndex: Int,
                leftViews: [TabPresentation]? = nil, rightViews: [TabPresentation]? = nil, activeLeft: Bool? = nil) {
        self.left = left
        self.right = right
        self.leftIndex = leftIndex
        self.rightIndex = rightIndex
        self.leftViews = leftViews
        self.rightViews = rightViews
        self.activeLeft = activeLeft
    }
}
