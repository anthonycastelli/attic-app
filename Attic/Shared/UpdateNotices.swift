import AtticAPI
import AtticKit
import Foundation
import Observation
import StoreKit
import UserNotifications
#if os(macOS)
    import AppKit
#else
    import UIKit
#endif

/// Says when there's a newer Attic: the app itself, from its GitHub releases, and, for
/// admins, the server, from what the server reports in its server info. Each new version
/// gets one system notification, and stays in the menu bar panel (Mac) or the Account tab
/// (iPhone and iPad) until it's installed.
///
/// Updating the app downloads the Mac build attached to the release and opens it. iOS
/// can't install an app from GitHub, so there it opens TestFlight when Attic came from
/// TestFlight, otherwise the release page. A server update opens Server › Update in the
/// server's web app, where an admin installs it.
@MainActor
@Observable
final class UpdateNotices {
    static let shared = UpdateNotices()
    nonisolated static let category = "com.anthony.Attic.update"
    /// How often to ask GitHub about the app.
    static let interval: TimeInterval = 6 * 3600
    private static let lastCheckKey = "updates.lastAppCheck"
    private static let latestKey = "updates.latestApp"
    /// The versions already announced, like `app-0.2.5` and `server-0.2.6`.
    private static let notifiedKey = "updates.notified"

    enum Download: Equatable {
        case idle
        case downloading
        case failed(String)
    }

    /// The newer app release, if there is one.
    private(set) var appUpdate: AppRelease?
    /// The newer server release, for admins.
    private(set) var serverUpdate: ServerRelease?
    private(set) var serverUpdatePage: URL?
    private(set) var download = Download.idle

    @ObservationIgnored private let releases = AppReleases()
    @ObservationIgnored private var pollTask: Task<Void, Never>?
    @ObservationIgnored private var checking = false
    #if DEBUG
        @ObservationIgnored private var isFrozen = false

        /// For the Mac's snapshot mode: shows these updates and stops checking for real ones.
        func showForSnapshot(app: AppRelease?, server: ServerRelease?, page: URL?) {
            self.isFrozen = app != nil || server != nil
            self.appUpdate = app
            self.serverUpdate = server
            self.serverUpdatePage = page
        }
    #endif

    static var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    init() {
        if let data = UserDefaults.standard.data(forKey: Self.latestKey),
           let cached = try? JSONDecoder().decode(AppRelease.self, from: data),
           cached.isNewer(than: Self.appVersion)
        {
            self.appUpdate = cached
        }
    }

    // MARK: Checking

    /// Takes in the server's news from `account`, and asks GitHub about the app when the
    /// last look is older than `interval` (or `force`).
    func check(account: ServerAccount?, force: Bool = false) async {
        #if DEBUG
            guard !self.isFrozen else { return }
        #endif
        self.serverUpdate = account?.serverUpdate
        self.serverUpdatePage = account?.serverUpdatePageURL
        if let server = self.serverUpdate, let page = self.serverUpdatePage {
            await self.announce(
                key: "server-\(server.version)",
                title: String(localized: "Attic \(server.version) is available for your server"),
                body: String(localized: "Install it from Server › Update in Attic on the web."),
                url: page,
            )
        }

        guard !self.checking else { return }
        let last = UserDefaults.standard.object(forKey: Self.lastCheckKey) as? Date ?? .distantPast
        if force || Date().timeIntervalSince(last) > Self.interval {
            self.checking = true
            defer { self.checking = false }
            if let latest = try? await self.releases.latest() {
                UserDefaults.standard.set(Date(), forKey: Self.lastCheckKey)
                UserDefaults.standard.set(try? JSONEncoder().encode(latest), forKey: Self.latestKey)
                self.appUpdate = latest.isNewer(than: Self.appVersion) ? latest : nil
            }
        }
        if let app = self.appUpdate {
            #if os(macOS)
                let body = String(localized: "You have \(Self.appVersion). Click to download the new version.")
            #else
                let body = String(localized: "You have \(Self.appVersion). Tap to see how to update.")
            #endif
            await self.announce(
                key: "app-\(app.version)",
                title: String(localized: "Attic \(app.version) is available"),
                body: body,
                url: app.url,
            )
        }
    }

    /// Checks now and every hour while Attic runs (GitHub itself is asked every six).
    func start(_ model: AppModel) {
        self.pollTask?.cancel()
        self.pollTask = Task { [weak self, weak model] in
            while !Task.isCancelled {
                await self?.check(account: model?.account)
                try? await Task.sleep(for: .seconds(3600))
            }
        }
    }

    func stop() {
        self.pollTask?.cancel()
        self.pollTask = nil
    }

    /// One notification per version, posted once the system allows notifications.
    private func announce(key: String, title: String, body: String, url: URL) async {
        guard NotificationType.updates.isOn() else { return }
        var notified = UserDefaults.standard.stringArray(forKey: Self.notifiedKey) ?? []
        guard !notified.contains(key) else { return }
        let center = UNUserNotificationCenter.current()
        let status = await center.notificationSettings().authorizationStatus
        guard status == .authorized || status == .provisional else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.categoryIdentifier = Self.category
        content.userInfo = ["url": url.absoluteString, "kind": key.hasPrefix("app-") ? "app" : "server"]
        do {
            try await center.add(UNNotificationRequest(identifier: "\(Self.category).\(key)", content: content, trigger: nil))
            notified.append(key)
            UserDefaults.standard.set(Array(notified.suffix(20)), forKey: Self.notifiedKey)
        } catch {}
    }

    /// A notification of ours was opened.
    func open(_ userInfo: [AnyHashable: Any]) async {
        if userInfo["kind"] as? String == "app" {
            await self.updateApp()
        } else if let page = (userInfo["url"] as? String).flatMap(URL.init(string:)) {
            Self.openURL(page)
        }
    }

    // MARK: Updating

    func openServerUpdatePage() {
        if let page = self.serverUpdatePage { Self.openURL(page) }
    }

    /// Mac: downloads the new version's disk image or zip into Downloads and opens it, or
    /// opens the release page when the release has no Mac build. iOS: TestFlight, or the
    /// release page.
    func updateApp() async {
        guard let release = self.appUpdate else { return }
        #if os(macOS)
            guard let asset = release.macDownload else {
                Self.openURL(release.url)
                return
            }
            guard self.download != .downloading else { return }
            self.download = .downloading
            do {
                let (temporary, response) = try await URLSession.shared.download(from: asset.downloadURL)
                guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
                let destination = Self.freeDownloadsURL(for: asset.name)
                try FileManager.default.moveItem(at: temporary, to: destination)
                self.download = .idle
                NSWorkspace.shared.activateFileViewerSelecting([destination])
                NSWorkspace.shared.open(destination)
            } catch {
                self.download = .failed(error.localizedDescription)
            }
        #else
            if await Self.isFromTestFlight, let testFlight = URL(string: "itms-beta://") {
                Self.openURL(testFlight)
            } else {
                Self.openURL(release.url)
            }
        #endif
    }

    private static func openURL(_ url: URL) {
        #if os(macOS)
            NSWorkspace.shared.open(url)
        #else
            UIApplication.shared.open(url)
        #endif
    }

    #if os(macOS)
        /// `Attic-0.2.5.dmg` in Downloads, or `Attic-0.2.5 2.dmg` when that's taken.
        private static func freeDownloadsURL(for name: String) -> URL {
            let folder = URL.downloadsDirectory
            let base = (name as NSString).deletingPathExtension
            let ext = (name as NSString).pathExtension
            var candidate = folder.appending(path: name)
            var number = 2
            while FileManager.default.fileExists(atPath: candidate.path(percentEncoded: false)) {
                candidate = folder.appending(path: "\(base) \(number)" + (ext.isEmpty ? "" : ".\(ext)"))
                number += 1
            }
            return candidate
        }
    #else
        /// TestFlight installs run in the App Store's sandbox environment.
        private static var isFromTestFlight: Bool {
            get async {
                guard let result = try? await AppTransaction.shared else { return false }
                return result.unsafePayloadValue.environment == .sandbox
            }
        }
    #endif
}
