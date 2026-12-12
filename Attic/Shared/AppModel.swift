import AtticAPI
import AtticKit
import Foundation
import Observation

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

    /// Starts watching the network and the change feed. Called once at launch and after
    /// sign-in.
    func start() {
        guard let client, self.listener == nil else { return }
        let connection = client.connection
        self.routeTask = Task {
            await connection.startMonitoring()
            for await route in await connection.routes() {
                self.route = route
            }
        }
        let listener = ChangeListener(client: client, domains: self.domains)
        listener.start()
        self.listener = listener
        Task {
            _ = try? await client.serverInfo()
            if let user = try? await client.me() {
                self.account?.user = user
            }
            self.route = await connection.currentRoute()
        }
    }

    func signedIn(_ client: AtticClient) async {
        self.client = client
        self.account = await client.account
        self.phase = .signedIn
        self.start()
    }

    func refreshAccount() async {
        guard let client else { return }
        if let user = try? await client.me() { self.account?.user = user }
    }

    func signOut() async {
        self.listener?.stop()
        self.listener = nil
        self.routeTask?.cancel()
        await self.client?.signOut()
        await self.domains.removeAll()
        self.client = nil
        self.account = nil
        self.phase = .signedOut
        self.route = .offline
    }
}
