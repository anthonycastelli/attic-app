import AtticAPI
import Foundation
import Network

/// Which address the device is using right now.
public enum Route: Sendable, Hashable {
    /// On the home network, straight to the NAS.
    case home(URL)
    /// Away, through the public address.
    case away(URL)
    /// Neither answered.
    case offline

    public var baseURL: URL? {
        switch self {
        case let .home(url), let .away(url): url
        case .offline: nil
        }
    }

    public var isHome: Bool {
        if case .home = self { true } else { false }
    }
}

/// Picks the home or the public address and switches as the network changes.
///
/// The home address is tried first. It counts only if the server there reports the same
/// server ID, so a different Attic on a friend's network is never mistaken for this one.
/// A network change (Wi-Fi to cellular, joining another network) drops the choice and the
/// next request makes it again.
public actor Connection {
    public private(set) var account: ServerAccount
    /// Where a change of addresses the server reports is saved, so the app and its
    /// extensions all follow it.
    nonisolated let store: AccountStore?
    nonisolated let session: URLSession
    nonisolated let trust: TrustDelegate
    private var route: Route?
    private var routeCheckedAt: Date = .distantPast
    private var probing: Task<Probe, Never>?
    /// The host of an address that last answered as a different server, if neither address
    /// answered as this one.
    public private(set) var differentServerHost: String?
    private var monitor: NWPathMonitor?
    private var continuations: [UUID: AsyncStream<Route>.Continuation] = [:]

    /// How long a working route is kept before it's checked again in the background.
    static let routeLifetime: TimeInterval = 300

    public init(account: ServerAccount, store: AccountStore? = nil) {
        self.account = account
        self.store = store
        let trust = TrustDelegate()
        self.trust = trust
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 30
        configuration.waitsForConnectivity = false
        configuration.httpAdditionalHeaders = ["User-Agent": "Attic/\(Self.appVersion) (\(Self.platform.rawValue))"]
        self.session = URLSession(configuration: configuration, delegate: trust, delegateQueue: nil)
        Self.applyTrust(for: account, to: trust)
    }

    static func applyTrust(for account: ServerAccount, to trust: TrustDelegate) {
        if let host = account.lanURL?.host() {
            trust.setPolicy(account.homeTrust, for: host)
        }
    }

    public static var platform: DevicePlatform {
        #if os(macOS)
            .macOS
        #else
            .iOS
        #endif
    }

    static var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    public func update(_ account: ServerAccount) {
        let addressesChanged = account.lanURL != self.account.lanURL || account.remoteURL != self.account.remoteURL
        self.account = account
        Self.applyTrust(for: account, to: self.trust)
        if addressesChanged { self.invalidate() }
    }

    /// Starts watching the network; call once from the app. Extensions skip it and just
    /// re-probe when a request fails.
    public func startMonitoring() {
        guard self.monitor == nil else { return }
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] _ in
            Task { await self?.networkChanged() }
        }
        monitor.start(queue: DispatchQueue(label: "attic.path-monitor"))
        self.monitor = monitor
    }

    private func networkChanged() async {
        self.invalidate()
        _ = await self.currentRoute()
    }

    /// Forgets the current choice, after a network change or a failed request.
    public func invalidate() {
        self.route = nil
        self.routeCheckedAt = .distantPast
    }

    public func routes() -> AsyncStream<Route> {
        let id = UUID()
        let (stream, continuation) = AsyncStream<Route>.makeStream()
        self.continuations[id] = continuation
        if let route = self.route { continuation.yield(route) }
        continuation.onTermination = { [weak self] _ in
            Task { await self?.removeContinuation(id) }
        }
        return stream
    }

    private func removeContinuation(_ id: UUID) {
        self.continuations[id] = nil
    }

    /// The route to use now, probing if there isn't a fresh one.
    public func currentRoute() async -> Route {
        if let route = self.route, route != .offline, Date().timeIntervalSince(self.routeCheckedAt) < Self.routeLifetime {
            return route
        }
        if let probing { return await probing.value.route }
        self.reloadSavedAddresses()
        let account = self.account
        let session = self.session
        let task = Task { await Self.probe(account: account, session: session) }
        self.probing = task
        let probe = await task.value
        self.probing = nil
        self.differentServerHost = probe.route == .offline ? probe.differentServerHost : nil
        let trusted = self.account.homeTrust
        if let info = probe.info { self.adopt(info, over: probe.route) }
        self.set(probe.route)
        // Home may have been refused only for its certificate, which the server has just told
        // us how to check: look for it again with the next request, not in five minutes.
        if !probe.route.isHome, self.account.homeTrust != trusted { self.routeCheckedAt = .distantPast }
        return probe.route
    }

    /// Takes in the addresses the server reported while being probed. An admin may have
    /// turned remote access on, off or over to another address since sign-in; the device
    /// follows without signing in again. The route just found keeps working, so it stays.
    ///
    /// `route` is the one that just answered. A public address the server doesn't know about
    /// (the owner's own tunnel, not entered in Server › Network) is kept while it works.
    func adopt(_ info: ServerInfo, over route: Route? = nil) {
        var account = self.account
        account.update(with: info)
        if account.remoteURL == nil, case let .away(url) = route { account.remoteURL = url }
        guard account != self.account else { return }
        self.account = account
        Self.applyTrust(for: account, to: self.trust)
        try? self.store?.save(account)
    }

    /// Picks up what another process saved: the app learns of a new public address first,
    /// and an extension that has been running since before needs it once it's away from home.
    private func reloadSavedAddresses() {
        guard let saved = self.store?.load(), saved.serverID == self.account.serverID,
              saved.deviceID == self.account.deviceID, saved != self.account else { return }
        self.account = saved
        Self.applyTrust(for: saved, to: self.trust)
    }

    /// Saves the person's latest details, on top of whatever addresses are saved now.
    func setUser(_ user: UserDTO) {
        self.reloadSavedAddresses()
        guard self.account.user != user else { return }
        self.account.user = user
        try? self.store?.save(self.account)
    }

    private func set(_ route: Route) {
        let changed = route != self.route
        self.route = route
        self.routeCheckedAt = Date()
        if changed {
            for continuation in self.continuations.values { continuation.yield(route) }
        }
    }

    public func baseURL() async throws -> URL {
        guard let url = await self.currentRoute().baseURL else {
            if let host = self.differentServerHost { throw AtticClientError.differentServer(host: host) }
            throw AtticClientError.offline
        }
        return url
    }

    struct Probe: Sendable {
        var route: Route
        var differentServerHost: String?
        /// What this server said about itself, when one of its addresses answered.
        var info: ServerInfo?
    }

    enum Answer: Equatable {
        case thisServer(ServerInfo)
        case differentServer
        case none
    }

    static func probe(account: ServerAccount, session: URLSession) async -> Probe {
        var different: String?
        if let lan = account.lanURL {
            switch await self.answer(lan, serverID: account.serverID, session: session, timeout: 2) {
            case let .thisServer(info): return Probe(route: .home(lan), info: info)
            case .differentServer: different = lan.host()
            case .none: break
            }
        }
        if let remote = account.remoteURL {
            switch await self.answer(remote, serverID: account.serverID, session: session, timeout: 10) {
            case let .thisServer(info): return Probe(route: .away(remote), info: info)
            case .differentServer: different = remote.host()
            case .none: break
            }
        }
        return Probe(route: .offline, differentServerHost: different)
    }

    static func answer(_ base: URL, serverID: UUID, session: URLSession, timeout: TimeInterval) async -> Answer {
        var request = URLRequest(url: base.appending(path: Endpoint.serverInfo))
        request.timeoutInterval = timeout
        guard let (data, response) = try? await session.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let info = try? AtticJSON.makeDecoder().decode(ServerInfo.self, from: data)
        else { return .none }
        return info.serverID == serverID ? .thisServer(info) : .differentServer
    }
}
