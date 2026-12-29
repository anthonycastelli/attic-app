import AtticAPI
import AtticKit
import Foundation
import Observation
import WidgetKit

/// What the app knows: whether it's signed in, which address it's using, and the
/// person's account. One per process.
@Observable
final class AppModel {
    enum Phase: Equatable {
        case signedOut
        case signedIn
    }

    private(set) var phase: Phase
    private(set) var client: AtticClient?
    private(set) var account: ServerAccount?
    private(set) var route: Route = .offline
    /// Set while the saved address answers as a different Attic server.
    private(set) var differentServerHost: String?
    /// Why the app went back to sign-in on its own, shown on the welcome screen.
    private(set) var signedOutReason: String?
    var lastError: String?

    let domains = DomainManager()
    let sync: SyncStatus
    @ObservationIgnored private var listener: ChangeListener?
    @ObservationIgnored private var routeTask: Task<Void, Never>?

    init() {
        self.sync = SyncStatus(domains: self.domains)
        if let client = AtticClient.restore() {
            self.client = client
            self.account = client.store.load()
            self.phase = .signedIn
        } else {
            self.phase = .signedOut
        }
        self.start()
    }

    #if DEBUG
        /// For the Mac's snapshot mode: a model around a client signed in for the run only,
        /// without the change listener or the route monitor.
        init(snapshotClient client: AtticClient?, account: ServerAccount?) {
            self.sync = SyncStatus(domains: self.domains)
            self.client = client
            self.account = account
            self.phase = client == nil ? .signedOut : .signedIn
            self.route = account?.lanURL.map(Route.home) ?? .offline
        }
    #endif

    /// Starts watching the network and the change feed. Called once at launch and after
    /// sign-in.
    func start() {
        guard let client, self.listener == nil else { return }
        let connection = client.connection
        self.routeTask = Task {
            await connection.startMonitoring()
            for await route in await connection.routes() {
                self.route = route
                // Probing re-reads the server's addresses; show the ones it reports now.
                self.account = await connection.account
                self.differentServerHost = await connection.differentServerHost
                if route != .offline {
                    await self.domains.serverIsReachable()
                    self.listener?.reconnect()
                }
            }
        }
        let listener = ChangeListener(client: client, domains: self.domains, onChanges: {
            #if os(macOS)
                // Files added to a shared folder are news: check Activity now, not in a minute.
                ActivityAlerts.shared.checkSoon(client)
            #endif
        }, onNeedsSignIn: { [weak self] error in
            await self?.handle(error)
        })
        listener.start()
        self.listener = listener
        #if os(macOS)
            // The Mac runs in the menu bar all day, so it posts Activity as it happens.
            ActivityAlerts.shared.start(client)
            // And says when a new Attic is out, for the app or (for admins) the server.
            UpdateNotices.shared.start(self)
        #endif
        Task {
            do {
                _ = try await client.serverInfo()
                _ = try await client.me()
                self.account = await client.account
                // The server info just read says whether the server has an update.
                await UpdateNotices.shared.check(account: self.account)
            } catch {
                await self.handle(error)
            }
            self.route = await connection.currentRoute()
            self.differentServerHost = await connection.differentServerHost
        }
    }

    /// Reacts to an error only signing in again fixes. A server that no longer accepts this
    /// device ends the session right away. A different server at the saved address waits
    /// for the person to choose Sign In Again, since it may just be another network where
    /// that address belongs to someone else.
    func handle(_ error: any Error) async {
        guard let error = error as? AtticClientError, self.phase == .signedIn else { return }
        switch error {
        case .notSignedIn:
            await self.endSession(reason: String(localized: "This device was signed out of Attic. Sign in again to keep your files in sync."))
        case let .differentServer(host):
            self.differentServerHost = host
        default:
            break
        }
    }

    /// Goes back to sign-in after the server stopped accepting this device or was replaced.
    /// Nothing is sent to the server: it would refuse this device's token anyway.
    func signInAgain() async {
        let reason = self.differentServerHost.map {
            String(localized: "A different Attic server is answering at \($0). Sign in to it to continue.")
        }
        await self.endSession(reason: reason)
    }

    private func endSession(reason: String?) async {
        self.stopListening()
        await self.client?.forget()
        await self.reset()
        self.signedOutReason = reason
    }

    private func stopListening() {
        self.listener?.stop()
        self.listener = nil
        ActivityAlerts.shared.stop()
        self.routeTask?.cancel()
        self.routeTask = nil
    }

    private func reset() async {
        await self.domains.removeAll()
        await ActivityAlerts.shared.reset()
        // The next account may not be an admin: forget the server's update.
        await UpdateNotices.shared.check(account: nil)
        DownloadPolicy.reset()
        #if os(iOS)
            CameraUploads.shared.signedOut()
        #endif
        self.client = nil
        self.account = nil
        self.phase = .signedOut
        self.route = .offline
        self.differentServerHost = nil
        self.signedOutReason = nil
    }

    func signedIn(_ client: AtticClient) async {
        self.signedOutReason = nil
        self.client = client
        self.account = await client.account
        #if os(iOS)
            if let account { CameraUploads.shared.signedIn(as: account.user.id) }
        #endif
        self.phase = .signedIn
        self.start()
    }

    func refreshAccount() async {
        guard let client else { return }
        do {
            self.account?.user = try await client.me()
            // The storage and recent-files widgets show what just changed.
            WidgetCenter.shared.reloadAllTimelines()
        } catch {
            await self.handle(error)
        }
    }

    func signOut() async {
        self.stopListening()
        await self.client?.signOut()
        await self.reset()
    }
}
