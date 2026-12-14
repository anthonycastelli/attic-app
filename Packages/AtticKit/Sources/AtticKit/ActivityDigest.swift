import AtticAPI
import Foundation

/// What to announce from a look at Activity, given what the last look saw.
public struct ActivityDigest: Equatable, Sendable {
    /// Unread notifications that are new, or cover more than last time ("added 3 files"
    /// became 5), newest first.
    public var fresh: [NotificationDTO]
    /// What to remember for next time: each unread notification's id and count.
    public var seen: [String: Int]
    /// Notifications read since, on any device, to take out of Notification Center.
    public var read: [String]

    /// With no earlier look (`stored` is nil), nothing is fresh: signing in shouldn't bring
    /// a flood of old news.
    public init(_ page: NotificationsPage, stored: [String: Int]?) {
        var seen: [String: Int] = [:]
        var fresh: [NotificationDTO] = []
        var read: [String] = []
        for note in page.notifications {
            let id = note.id.uuidString
            guard note.readAt == nil else {
                read.append(id)
                continue
            }
            seen[id] = note.count
            if let stored, stored[id] ?? 0 < note.count { fresh.append(note) }
        }
        self.fresh = fresh
        self.seen = seen
        self.read = read
    }
}
