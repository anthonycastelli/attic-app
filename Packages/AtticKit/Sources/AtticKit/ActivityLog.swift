import Foundation

/// The menu bar's Recent Activity: what this device downloaded, uploaded, created, renamed,
/// moved, deleted or kept as a conflicted copy. Written by the File Provider, read by the app, through the app group.
public enum ActivityLog {
    public enum Kind: String, Codable, Sendable {
        case uploaded
        case downloaded
        case conflict
        case linkCopied
        case created
        case renamed
        case moved
        case deleted

        /// Kinds that put a file on this device, for Recents.
        public var isFile: Bool {
            switch self {
            case .uploaded, .downloaded, .conflict: true
            case .linkCopied, .created, .renamed, .moved, .deleted: false
            }
        }
    }

    public struct Entry: Codable, Sendable, Hashable, Identifiable {
        public var id: UUID
        public var kind: Kind
        public var name: String
        public var at: Date

        public init(id: UUID = UUID(), kind: Kind, name: String, at: Date) {
            self.id = id
            self.kind = kind
            self.name = name
            self.at = at
        }
    }

    static let key = "activity"
    static let limit = 30

    public static func record(_ kind: Kind, name: String, defaults: UserDefaults = AppGroup.defaults) {
        var entries = self.entries(defaults: defaults)
        entries.insert(Entry(id: UUID(), kind: kind, name: name, at: Date()), at: 0)
        if let data = try? JSONEncoder().encode(Array(entries.prefix(self.limit))) {
            defaults.set(data, forKey: self.key)
        }
    }

    public static func entries(defaults: UserDefaults = AppGroup.defaults) -> [Entry] {
        guard let data = defaults.data(forKey: self.key) else { return [] }
        return (try? JSONDecoder().decode([Entry].self, from: data)) ?? []
    }
}
