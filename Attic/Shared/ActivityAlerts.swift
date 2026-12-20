import AtticAPI
import AtticKit
import Foundation
import Observation
import UserNotifications
#if os(macOS)
    import AppKit
#else
    import BackgroundTasks
#endif

/// Turns Activity on the server into system notifications ("Riley added 12 photos to
/// Family"). On the Mac they arrive as they happen, while Attic runs in the menu bar. On
/// iPhone they arrive when iOS lets Attic check in the background, which can be late.
@MainActor
@Observable
final class ActivityAlerts: NSObject, UNUserNotificationCenterDelegate {
    static let shared = ActivityAlerts()
    nonisolated static let category = "com.anthony.Attic.activity"
    /// The setting: on unless turned off. Without the system's permission nothing shows anyway.
    nonisolated static let enabledKey = "activityAlerts"
    /// Each unread notification's id and the count last shown for it.
    private static let seenKey = "activityAlerts.seen"
    /// The most shown one by one; a bigger batch becomes one "N new" notification.
    private static let maxSeparate = 4

    /// Set when a notification is opened on iPhone; the tabs switch to Activity and clear it.
    var wantsActivity = false

    @ObservationIgnored private var checking = false
    @ObservationIgnored private var pollTask: Task<Void, Never>?
    @ObservationIgnored private var webActivityURL: URL?

    static var isEnabled: Bool {
        UserDefaults.standard.object(forKey: Self.enabledKey) as? Bool ?? true
    }

    /// Call at launch, before it finishes, so opening a notification reaches Attic.
    func install() {
        UNUserNotificationCenter.current().delegate = self
    }

    // MARK: Checking

    /// Fetches Activity and shows what's new since the last look, when `post` is set.
    func check(_ client: AtticClient, post: Bool) async {
        guard !self.checking, await client.account.supports(.notifications) else { return }
        self.checking = true
        defer { self.checking = false }
        self.webActivityURL = await client.account.webURL?.appending(path: "activity")
        guard let page = try? await client.notifications() else { return }
        await self.record(page, post: post)
    }

    /// Remembers what `page` holds. With `post`, shows the unread ones that are new or have
    /// grown ("added 3 files" became 5) since the last look. The very first look only
    /// remembers, so signing in doesn't bring a flood of old news.
    func record(_ page: NotificationsPage, post: Bool) async {
        let stored = UserDefaults.standard.dictionary(forKey: Self.seenKey) as? [String: Int]
        let digest = ActivityDigest(page, stored: stored)
        UserDefaults.standard.set(digest.seen, forKey: Self.seenKey)
        let (fresh, read) = (digest.fresh, digest.read)

        let center = UNUserNotificationCenter.current()
        // Read on another device or the web: take it out of Notification Center here too.
        center.removeDeliveredNotifications(withIdentifiers: read)
        #if os(iOS)
            try? await center.setBadgeCount(Self.isEnabled ? page.unreadCount : 0)
        #endif
        guard post, Self.isEnabled, !fresh.isEmpty else { return }
        if fresh.count > Self.maxSeparate {
            let content = UNMutableNotificationContent()
            content.body = String(localized: "\(fresh.count) new in Activity, from \(Self.names(fresh)).")
            content.categoryIdentifier = Self.category
            content.sound = .default
            try? await center.add(UNNotificationRequest(identifier: "\(Self.category).summary", content: content, trigger: nil))
            return
        }
        // Oldest first, so the newest ends up on top.
        for note in fresh.reversed() {
            let content = UNMutableNotificationContent()
            content.body = note.text
            content.categoryIdentifier = Self.category
            if let item = note.itemID { content.threadIdentifier = item.uuidString }
            // A mention or a file sent to you is for you; the rest arrive quietly.
            if note.kind == .mention || note.kind == .fileRequest { content.sound = .default }
            // The same id replaces an earlier one when a burst grows.
            try? await center.add(UNNotificationRequest(identifier: note.id.uuidString, content: content, trigger: nil))
        }
    }

    /// Everything was read in Attic: clear its notifications and the badge.
    func clearDelivered() async {
        let center = UNUserNotificationCenter.current()
        let delivered = await center.deliveredNotifications()
        center.removeDeliveredNotifications(withIdentifiers: delivered
            .filter { $0.request.content.categoryIdentifier == Self.category }
            .map(\.request.identifier))
        #if os(iOS)
            try? await center.setBadgeCount(0)
        #endif
    }

    /// Forgets what was seen, at sign-out, so another account starts fresh.
    func reset() async {
        self.stop()
        UserDefaults.standard.removeObject(forKey: Self.seenKey)
        await self.clearDelivered()
    }

    private static func names(_ notes: [NotificationDTO]) -> String {
        var names: [String] = []
        for note in notes {
            if let name = note.actorName, !names.contains(name) { names.append(name) }
        }
        return names.prefix(3).formatted(.list(type: .and))
    }

    // MARK: Mac: while running

    /// Checks every minute while signed in. Changes to files also check right away, through
    /// `checkSoon`, so uploads into a shared folder show at once.
    func start(_ client: AtticClient) {
        self.pollTask?.cancel()
        self.pollTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.check(client, post: true)
                try? await Task.sleep(for: .seconds(60))
            }
        }
    }

    func checkSoon(_ client: AtticClient) {
        Task { await self.check(client, post: true) }
    }

    func stop() {
        self.pollTask?.cancel()
        self.pollTask = nil
    }

    // MARK: iPhone: in the background

    #if os(iOS)
        nonisolated static let taskIdentifier = "com.anthony.Attic.activity"

        /// Called once at launch, before the app finishes launching.
        nonisolated static func registerBackgroundTask() {
            BGTaskScheduler.shared.register(forTaskWithIdentifier: self.taskIdentifier, using: .main) { task in
                // The task object is only touched on the main queue, where iOS hands it over.
                nonisolated(unsafe) let task = task
                Task { @MainActor in
                    guard Self.isEnabled, let client = AtticClient.restore() else {
                        task.setTaskCompleted(success: true)
                        return
                    }
                    let check = Task {
                        await ActivityAlerts.shared.check(client, post: true)
                        // New versions of Attic are news too; GitHub is asked at most every six hours.
                        await UpdateNotices.shared.check(account: await client.account)
                    }
                    task.expirationHandler = { check.cancel() }
                    await check.value
                    Self.scheduleBackground()
                    task.setTaskCompleted(success: true)
                }
            }
        }

        /// Asks iOS to wake Attic to check again; iOS decides when, often hours apart.
        static func scheduleBackground() {
            guard Self.isEnabled else { return }
            let request = BGAppRefreshTaskRequest(identifier: Self.taskIdentifier)
            request.earliestBeginDate = Date(timeIntervalSinceNow: 15 * 60)
            try? BGTaskScheduler.shared.submit(request)
        }
    #endif

    // MARK: UNUserNotificationCenterDelegate

    nonisolated func userNotificationCenter(
        _: UNUserNotificationCenter, willPresent _: UNNotification,
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    nonisolated func userNotificationCenter(_: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        // Update notices share this delegate: there's one per app.
        if response.notification.request.content.categoryIdentifier == UpdateNotices.category {
            nonisolated(unsafe) let userInfo = response.notification.request.content.userInfo
            await UpdateNotices.shared.open(userInfo)
            return
        }
        guard response.notification.request.content.categoryIdentifier == Self.category else { return }
        await MainActor.run {
            #if os(macOS)
                // The Mac app has no Activity list of its own: the web page shows it.
                if let url = self.webActivityURL { NSWorkspace.shared.open(url) }
            #else
                self.wantsActivity = true
            #endif
        }
    }
}
