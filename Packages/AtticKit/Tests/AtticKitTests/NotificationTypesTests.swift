import AtticAPI
@testable import AtticKit
import Foundation
import Testing

struct NotificationTypesTests {
    private let defaults: UserDefaults
    private let old: UserDefaults

    init() throws {
        self.defaults = try #require(UserDefaults(suiteName: "NotificationTypesTests-\(UUID().uuidString)"))
        self.old = try #require(UserDefaults(suiteName: "NotificationTypesTests-\(UUID().uuidString)"))
    }

    private func page(_ kinds: [NotificationDTO.Kind], unread: Int? = nil) -> NotificationsPage {
        NotificationsPage(notifications: kinds.map {
            NotificationDTO(id: UUID(), kind: $0, text: "", itemID: nil, itemName: nil,
                            actorName: nil, count: 1, createdAt: Date(), readAt: nil)
        }, unreadCount: unread ?? kinds.count)
    }

    @Test func eachTypeTurnsOffAlone() {
        NotificationType.addedFiles.setOn(false, in: self.defaults)
        #expect(!NotificationSettings.shows(.added, in: self.defaults))
        for kind in [NotificationDTO.Kind.comment, .mention, .fileRequest, .init(rawValue: "new")] {
            #expect(NotificationSettings.shows(kind, in: self.defaults))
        }
    }

    @Test func badgeLeavesOutTypesThatAreOff() {
        NotificationType.addedFiles.setOn(false, in: self.defaults)
        #expect(NotificationSettings.badgeCount(self.page([.added, .added, .comment]), in: self.defaults) == 1)
        NotificationSettings.setShowsActivity(false, in: self.defaults)
        #expect(NotificationSettings.badgeCount(self.page([.comment], unread: 150), in: self.defaults) == 0)
    }

    @Test func onlyWhatsForYouMakesASound() {
        #expect(!NotificationSettings.playsSound(for: [.added, .comment], in: self.defaults))
        #expect(NotificationSettings.playsSound(for: [.added, .mention], in: self.defaults))
        NotificationSettings.setPlaysSounds(false, in: self.defaults)
        #expect(!NotificationSettings.playsSound(for: [.mention, .fileRequest], in: self.defaults))
    }

    @Test func turningActivityOnKeepsChoices() {
        NotificationType.addedFiles.setOn(false, in: self.defaults)
        NotificationSettings.setShowsActivity(true, in: self.defaults)
        #expect(!NotificationType.addedFiles.isOn(in: self.defaults))
        NotificationSettings.setShowsActivity(false, in: self.defaults)
        NotificationSettings.setShowsActivity(true, in: self.defaults)
        #expect(NotificationType.addedFiles.isOn(in: self.defaults))
    }

    @Test func theOldSwitchCarriesOverOnce() {
        self.old.set(false, forKey: "activityAlerts")
        NotificationSettings.migrate(from: self.old, to: self.defaults)
        #expect(!NotificationSettings.showsActivity(in: self.defaults))
        #expect(NotificationType.updates.isOn(in: self.defaults))
        NotificationType.comments.setOn(true, in: self.defaults)
        NotificationSettings.migrate(from: self.old, to: self.defaults)
        #expect(NotificationType.comments.isOn(in: self.defaults))
    }
}
