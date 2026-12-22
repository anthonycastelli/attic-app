import AtticAPI
@testable import AtticKit
import AtticSampleData
import Foundation
import Testing

struct AtticKitTests {
    @Test func syncAnchorsRoundTripAndNameTheirServer() throws {
        let anchor = SyncAnchor(seq: 4182, serverID: SampleData.serverID)
        let decoded = try #require(SyncAnchor(data: anchor.data))
        #expect(decoded == anchor)
        #expect(SyncAnchor(data: Data("garbage".utf8)) == nil)
        #expect(SyncAnchor(seq: 1, serverID: SampleData.serverID) < anchor)
        #expect(decoded.generation == SyncAnchor.currentGeneration)
        // Anchors from before the working set listed everything are an older generation.
        let old = try #require(SyncAnchor(data: Data("\(SampleData.serverID.uuidString):77".utf8)))
        #expect(old.seq == 77 && old.generation == 1)
    }

    @Test func pageCursorsTreatEmptyAsTheStart() {
        #expect(PageCursor.cursor(from: Data()) == nil)
        #expect(PageCursor.cursor(from: PageCursor.data("Recipes.numbers")) == "Recipes.numbers")
    }

    @Test func fingerprintsAreGroupedForReading() {
        let pin = "3f2a91c0d4e5b6a7" + String(repeating: "0", count: 48)
        #expect(CertificateTrust.displayFingerprint(pin) == "3F2A 91C0 D4E5 B6A7")
    }

    @Test func accountsSaveToTheGroupFolder() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let store = AccountStore(directory: folder)
        #expect(store.load() == nil)
        try store.save(SampleData.account)
        #expect(store.load() == SampleData.account)
    }

    @Test func serverInfoUpdatesAddressesButKeepsTheHomeOneIfUnreported() {
        var account = SampleData.account
        account.update(with: ServerInfo(
            serverID: SampleData.serverID,
            name: "The Smiths",
            version: "1.0.3",
            apiVersion: 1,
            lanURL: nil,
            remoteURL: URL(string: "https://files.smithfamily.net"),
            publicLinksEnabled: true,
            mcpEnabled: false,
            lanCertificatePin: "abc",
        ))
        #expect(account.serverName == "The Smiths")
        #expect(account.lanURL == URL(string: "https://attic.local"))
        #expect(account.remoteURL == URL(string: "https://files.smithfamily.net"))
        #expect(account.certificatePin == "abc")
    }

    @Test func theAppKeepsToHTTPSAtHomeWhileBrowsersGetHTTP() {
        var account = SampleData.account
        account.remoteURL = nil
        account.update(with: ServerInfo(
            serverID: SampleData.serverID,
            name: "The Smiths",
            version: "0.1.3",
            apiVersion: 1,
            lanURL: URL(string: "http://intersect.local:8080"),
            remoteURL: nil,
            publicLinksEnabled: true,
            mcpEnabled: false,
            lanCertificatePin: nil,
            lanSecureURL: URL(string: "https://intersect.local:8443"),
        ))
        #expect(account.lanURL == URL(string: "https://intersect.local:8443"))
        #expect(account.homeWebURL == URL(string: "http://intersect.local:8080"))
        #expect(account.webURL == URL(string: "http://intersect.local:8080"))
        account.remoteURL = URL(string: "https://files.smithfamily.net")
        #expect(account.webURL == URL(string: "https://files.smithfamily.net"))
    }

    @Test func aNewRemoteAddressIsSavedWithoutSigningInAgain() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let store = AccountStore(directory: folder)
        try store.save(SampleData.account)
        let connection = Connection(account: SampleData.account, store: store)
        let info = { (remote: String?) in
            ServerInfo(
                serverID: SampleData.serverID, name: SampleData.account.serverName, version: "0.1.4", apiVersion: 1,
                lanURL: SampleData.account.lanURL, remoteURL: remote.flatMap(URL.init(string:)),
                publicLinksEnabled: true, mcpEnabled: false, lanCertificatePin: SampleData.account.certificatePin,
            )
        }
        // An admin moved remote access to Tailscale.
        await connection.adopt(info("https://attic.tail1234.ts.net"))
        #expect(await connection.account.remoteURL == URL(string: "https://attic.tail1234.ts.net"))
        #expect(store.load()?.remoteURL == URL(string: "https://attic.tail1234.ts.net"))
        #expect(store.load()?.user == SampleData.account.user)
        // Then turned it off.
        await connection.adopt(info(nil))
        #expect(store.load()?.remoteURL == nil)
        // An address the server doesn't know about stays while it's the one answering.
        let own = URL(string: "https://files.example.com")!
        await connection.adopt(info(nil), over: .away(own))
        #expect(store.load()?.remoteURL == own)
        // Saving the person's details keeps an address another process saved meanwhile.
        var other = try #require(store.load())
        other.remoteURL = URL(string: "https://new.example.com")
        try store.save(other)
        var user = other.user
        user.displayName = "Renamed"
        await connection.setUser(user)
        #expect(store.load()?.remoteURL == other.remoteURL)
        #expect(store.load()?.user.displayName == "Renamed")
    }

    @Test func apiErrorsDecodeIntoTheirCodes() {
        let body = Data(#"{"error":"version_conflict","reason":"Changed elsewhere."}"#.utf8)
        let error = AtticClient.error(data: body, status: 409)
        #expect(error.code == .versionConflict)
        #expect(AtticClient.error(data: Data("<html>".utf8), status: 502) == .invalidResponse(status: 502))
    }

    @Test func routesKnowWhetherTheyreHome() {
        #expect(Route.home(URL(string: "https://attic.local")!).isHome)
        #expect(!Route.away(URL(string: "https://attic.example.com")!).isHome)
        #expect(Route.offline.baseURL == nil)
    }

    @Test func onlySessionErrorsNeedSigningInAgain() {
        #expect(AtticClientError.notSignedIn.needsSignIn)
        #expect(AtticClientError.differentServer(host: "127.0.0.1").needsSignIn)
        #expect(!AtticClientError.offline.needsSignIn)
        #expect(!AtticClientError.invalidResponse(status: 500).needsSignIn)
        #expect(!AtticClientError.needsSignIn(URLError(.timedOut)))
        #expect(AtticClientError.differentServer(host: "nas.local").localizedDescription.contains("nas.local"))
    }

    @Test func activityRecordsRenamesAndDeletions() throws {
        let defaults = try #require(UserDefaults(suiteName: "activity-\(UUID())"))
        ActivityLog.record(.renamed, name: "Taxes", defaults: defaults)
        ActivityLog.record(.deleted, name: "old.pdf", defaults: defaults)
        let entries = ActivityLog.entries(defaults: defaults)
        #expect(entries.map(\.kind) == [.deleted, .renamed])
        #expect(entries.map(\.name) == ["old.pdf", "Taxes"])
        #expect(!entries.contains { $0.kind.isFile })
    }

    @Test func downloadPolicyQueuesChangedItems() throws {
        let defaults = try #require(UserDefaults(suiteName: "downloads-\(UUID())"))
        let kept = UUID(), freed = UUID()
        DownloadPolicy.set(.keep, for: kept, defaults: defaults)
        DownloadPolicy.set(.onDemand, for: freed, defaults: defaults)
        #expect(DownloadPolicy.choice(for: kept, defaults: defaults) == .keep)
        #expect(DownloadPolicy.choice(for: freed, defaults: defaults) == .onDemand)
        #expect(Set(DownloadPolicy.takePending(defaults: defaults)) == [kept, freed])
        #expect(DownloadPolicy.takePending(defaults: defaults).isEmpty)

        DownloadPolicy.set(nil, for: kept, defaults: defaults)
        #expect(DownloadPolicy.choice(for: kept, defaults: defaults) == nil)
        #expect(DownloadPolicy.takePending(defaults: defaults) == [kept])
    }

    @Test func openFilesWaitToBeFreed() throws {
        let defaults = try #require(UserDefaults(suiteName: "evictions-\(UUID())"))
        let open = UUID(), keptAgain = UUID()
        DownloadPolicy.queueEviction(open, defaults: defaults)
        DownloadPolicy.queueEviction(keptAgain, defaults: defaults)
        #expect(Set(DownloadPolicy.queuedEvictions(defaults: defaults)) == [open, keptAgain])

        // Keep Downloaded again cancels the wait.
        DownloadPolicy.set(.keep, for: keptAgain, defaults: defaults)
        #expect(DownloadPolicy.queuedEvictions(defaults: defaults) == [open])
        DownloadPolicy.finishEviction(open, defaults: defaults)
        #expect(DownloadPolicy.queuedEvictions(defaults: defaults).isEmpty)

        let busy = NSError(domain: NSPOSIXErrorDomain, code: Int(EBUSY))
        #expect(DownloadPolicy.isFileOpen(busy))
        #expect(DownloadPolicy.isFileOpen(NSError(domain: NSCocoaErrorDomain, code: 1, userInfo: [NSUnderlyingErrorKey: busy])))
        #expect(!DownloadPolicy.isFileOpen(CocoaError(.fileNoSuchFile)))
    }

    @Test func activityDigestAnnouncesOnlyWhatsNewOrGrew() {
        func note(_ id: UUID, count: Int = 1, read: Bool = false) -> NotificationDTO {
            NotificationDTO(id: id, kind: .added, text: "Riley added files", itemID: nil, itemName: nil,
                            actorName: "Riley", count: count, createdAt: Date(), readAt: read ? Date() : nil)
        }
        let (a, b, c) = (UUID(), UUID(), UUID())
        // The first look only remembers.
        let first = ActivityDigest(NotificationsPage(notifications: [note(a), note(b, read: true)], unreadCount: 1), stored: nil)
        #expect(first.fresh.isEmpty)
        #expect(first.seen == [a.uuidString: 1])
        #expect(first.read == [b.uuidString])
        // A new one, and a burst that grew, are fresh; one already seen isn't.
        let page = NotificationsPage(notifications: [note(c), note(a, count: 3), note(b, read: true)], unreadCount: 2)
        let next = ActivityDigest(page, stored: first.seen)
        #expect(next.fresh.map(\.id) == [c, a])
        #expect(ActivityDigest(page, stored: next.seen).fresh.isEmpty)
    }
}
