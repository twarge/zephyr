import Foundation

/// A user group (register `realm_user_groups`, `user_group` events),
/// system role groups included. Only what permission checks, mentions and
/// the compose typeahead need is modeled; fields beyond the id are lenient.
public struct UserGroup: Decodable, Sendable, Hashable, Identifiable {
    public var id: Int
    public var name: String
    public var description: String?
    public var members: [Int]?
    public var directSubgroupIds: [Int]?
    /// Role groups ("role:members", …), which the server maintains.
    public var isSystemGroup: Bool?
    /// Deactivated groups stay listed (the `include_deactivated_groups`
    /// capability, Zulip 10+) so old mentions of them still resolve.
    public var deactivated: Bool?
    /// Who may mention the group (Zulip 8+; before that, anyone could
    /// mention any group that isn't a system group).
    public var canMentionGroup: GroupSettingValue?

    private enum CodingKeys: String, CodingKey {
        case id, name, description, members, directSubgroupIds, isSystemGroup, deactivated
        case canMentionGroup
    }

    public init(
        id: Int, name: String = "", description: String? = nil, members: [Int]? = nil,
        directSubgroupIds: [Int]? = nil, isSystemGroup: Bool? = nil,
        deactivated: Bool? = nil, canMentionGroup: GroupSettingValue? = nil
    ) {
        self.id = id
        self.name = name
        self.description = description
        self.members = members
        self.directSubgroupIds = directSubgroupIds
        self.isSystemGroup = isSystemGroup
        self.deactivated = deactivated
        self.canMentionGroup = canMentionGroup
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(Int.self, forKey: .id)
        name = try container.decodeIfPresent(String.self, forKey: .name) ?? ""
        description = try container.decodeIfPresent(String.self, forKey: .description)
        members = try container.decodeIfPresent([Int].self, forKey: .members)
        directSubgroupIds = try container.decodeIfPresent([Int].self, forKey: .directSubgroupIds)
        isSystemGroup = try container.decodeIfPresent(Bool.self, forKey: .isSystemGroup)
        deactivated = try container.decodeIfPresent(Bool.self, forKey: .deactivated)
        canMentionGroup = try container.decodeIfPresent(
            GroupSettingValue.self, forKey: .canMentionGroup)
    }
}

/// The value of a group-based permission setting: a group id, or an
/// anonymous group of direct members and subgroups.
public enum GroupSettingValue: Decodable, Sendable, Hashable {
    case group(Int)
    case anonymous(members: [Int], subgroups: [Int])

    private enum CodingKeys: String, CodingKey {
        case directMembers, directSubgroups
    }

    public init(from decoder: Decoder) throws {
        if let id = try? decoder.singleValueContainer().decode(Int.self) {
            self = .group(id)
            return
        }
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self = .anonymous(
            members: try container.decodeIfPresent([Int].self, forKey: .directMembers) ?? [],
            subgroups: try container.decodeIfPresent([Int].self, forKey: .directSubgroups) ?? [])
    }

    /// Whether the user holds the permission; `groupIds` is every group
    /// the user belongs to, subgroup membership included.
    public func contains(userId: Int, groupIds: Set<Int>) -> Bool {
        switch self {
        case .group(let id):
            return groupIds.contains(id)
        case .anonymous(let members, let subgroups):
            return members.contains(userId) || !groupIds.isDisjoint(with: subgroups)
        }
    }
}
