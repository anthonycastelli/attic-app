import AtticAPI
import Foundation

/// The kinds of notification Attic posts on this device, each with its own switch in
/// Settings › Notifications. The switches live in the app group, so the File Provider
/// extension, which posts "Link copied", sees them too.
public enum NotificationType: String, CaseIterable, Sendable, Identifiable {
    case comments
    case mentions
    case addedFiles
    case fileRequests
    case linkCopied
    case updates

    public var id: String { self.rawValue }

    /// The ones that come from Activity on the server.
    public static let activity: [NotificationType] = [.comments, .mentions, .addedFiles, .fileRequests]

    /// The switch for an Activity kind; `nil` for one a newer server added.
    public init?(_ kind: NotificationDTO.Kind) {
        switch kind {
        case .comment: self = .comments
        case .mention: self = .mentions
        case .added: self = .addedFiles
        case .fileRequest: self = .fileRequests
        default: return nil
        }
    }

    /// For you in particular, so it plays a sound when sounds are on. The rest arrive quietly.
    public var playsSound: Bool { self == .mentions || self == .fileRequests }

    var key: String { "notifications.\(self.rawValue)" }

    /// On unless turned off.
    public func isOn(in defaults: UserDefaults = AppGroup.defaults) -> Bool {
        defaults.object(forKey: self.key) as? Bool ?? true
    }

    public func setOn(_ on: Bool, in defaults: UserDefaults = AppGroup.defaults) {
        defaults.set(on, forKey: self.key)
    }
}

/// What the switches in Settings › Notifications add up to.
public enum NotificationSettings {
    private static let soundKey = "notifications.sound"
    /// The one switch for all of Activity, from before each type had its own.
    private static let oldActivityKey = "activityAlerts"

    public static func playsSounds(in defaults: UserDefaults = AppGroup.defaults) -> Bool {
        defaults.object(forKey: self.soundKey) as? Bool ?? true
    }

    public static func setPlaysSounds(_ on: Bool, in defaults: UserDefaults = AppGroup.defaults) {
        defaults.set(on, forKey: self.soundKey)
    }

    /// Whether anything from Activity can be posted.
    public static func showsActivity(in defaults: UserDefaults = AppGroup.defaults) -> Bool {
        NotificationType.activity.contains { $0.isOn(in: defaults) }
    }

    /// Turns all of Activity on or off. On keeps the choices made one by one, unless they
    /// add up to nothing.
    public static func setShowsActivity(_ on: Bool, in defaults: UserDefaults = AppGroup.defaults) {
        if on, self.showsActivity(in: defaults) { return }
        for type in NotificationType.activity { type.setOn(on, in: defaults) }
    }

    /// Whether to post a notification of this kind. One a newer server added has no switch,
    /// so it follows the rest of Activity.
    public static func shows(_ kind: NotificationDTO.Kind, in defaults: UserDefaults = AppGroup.defaults) -> Bool {
        NotificationType(kind)?.isOn(in: defaults) ?? self.showsActivity(in: defaults)
    }

    /// Whether these, posted together, make a sound.
    public static func playsSound(for kinds: [NotificationDTO.Kind], in defaults: UserDefaults = AppGroup.defaults) -> Bool {
        self.playsSounds(in: defaults) && kinds.contains { NotificationType($0)?.playsSound == true }
    }

    /// The number for the app icon: unread notifications of the types that are on.
    public static func badgeCount(_ page: NotificationsPage, in defaults: UserDefaults = AppGroup.defaults) -> Int {
        // The page holds the newest hundred; the server's own count covers any beyond it.
        let hidden = page.notifications.count { $0.readAt == nil && !self.shows($0.kind, in: defaults) }
        return self.showsActivity(in: defaults) ? max(0, page.unreadCount - hidden) : 0
    }

    /// Carries the old single switch over: someone who had turned Activity off keeps all of
    /// it off. `old` is the app's own defaults, where that switch lived.
    public static func migrate(from old: UserDefaults = .standard, to defaults: UserDefaults = AppGroup.defaults) {
        guard let wasOn = old.object(forKey: self.oldActivityKey) as? Bool else { return }
        if !wasOn { self.setShowsActivity(false, in: defaults) }
        old.removeObject(forKey: self.oldActivityKey)
    }
}
