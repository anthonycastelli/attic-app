import AtticAPI
import CryptoKit
import Foundation

public enum AtticClientError: Error, Sendable, Equatable {
    /// The server answered with one of the shared error codes.
    case api(APIErrorCode, reason: String, item: ItemDTO?, status: Int)
    case notSignedIn
    /// Neither the home nor the public address answered.
    case offline
    /// An address answered, but as a different Attic server: the server was reinstalled
    /// or reset, or this is another network where the home address belongs to someone else.
    case differentServer(host: String)
    case invalidResponse(status: Int)

    /// The HTTP status the server answered with, if it answered.
    public var status: Int? {
        switch self {
        case let .api(_, _, _, status): status
        case let .invalidResponse(status): status
        default: nil
        }
    }

    public var code: APIErrorCode? {
        if case let .api(code, _, _, _) = self { code } else { nil }
    }

    /// Whether only signing in again fixes this: the server no longer accepts this
    /// device, or the saved address now belongs to a different server.
    public var needsSignIn: Bool {
        switch self {
        case .notSignedIn, .differentServer: true
        default: false
        }
    }

    public static func needsSignIn(_ error: any Error) -> Bool {
        (error as? AtticClientError)?.needsSignIn ?? false
    }
}

extension AtticClientError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case let .api(_, reason, _, _): reason
        case .notSignedIn: String(localized: "This device is signed out of Attic.", bundle: .module)
        case .offline: String(localized: "Can't reach your Attic server.", bundle: .module)
        case let .differentServer(host): String(localized: "A different Attic server is answering at \(host). If your server was reset or reinstalled, sign in again.", bundle: .module)
        case let .invalidResponse(status): String(localized: "The server sent an unexpected answer (\(status)).", bundle: .module)
        }
    }
}

/// What a new device learns about a server before signing in.
public struct ServerProbe: Sendable {
    public var url: URL
    public var info: ServerInfo
    /// The home certificate's root pin, when the address uses Caddy's own certificate.
    public var observedPin: String?
    /// Whether the system trusted the certificate without a pin (a public address). Never
    /// true for plain HTTP.
    public var isPubliclyTrusted: Bool

    public init(url: URL, info: ServerInfo, observedPin: String? = nil, isPubliclyTrusted: Bool) {
        self.url = url
        self.info = info
        self.observedPin = observedPin
        self.isPubliclyTrusted = isPubliclyTrusted
    }
}

/// Talks to one Attic server for the signed-in account.
public final class AtticClient: Sendable {
    public let store: AccountStore
    public let connection: Connection
    let tokens: Tokens

    public init(account: ServerAccount, store: AccountStore = AccountStore(), initialTokens: TokenResponse? = nil) {
        self.store = store
        self.connection = Connection(account: account, store: store)
        self.tokens = Tokens(store: store, initial: initialTokens)
    }

    /// The client for the saved account, if this device is signed in.
    public static func restore(store: AccountStore = AccountStore()) -> AtticClient? {
        // A Keychain that can't be read right now doesn't mean the token is gone.
        guard let account = store.load(), store.hasRefreshToken else { return nil }
        return AtticClient(account: account, store: store)
    }

    public var account: ServerAccount {
        get async { await self.connection.account }
    }

    // MARK: Before sign-in

    /// Asks an address what server it is. Accepts a home certificate on first use and
    /// reports its pin. A pin the person already has (from an invite link) must match.
    public static func probe(_ url: URL, expectedPin: String? = nil) async throws -> ServerProbe {
        let trust = TrustDelegate()
        let host = url.host() ?? ""
        let session = URLSession(configuration: .ephemeral, delegate: trust, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        var request = URLRequest(url: url.appending(path: Endpoint.serverInfo))
        request.timeoutInterval = 8

        // Publicly trusted first.
        trust.setPolicy(.system, for: host)
        if let (data, response) = try? await session.data(for: request) {
            let info = try Self.decode(ServerInfo.self, data: data, response: response)
            guard url.scheme == "http" else {
                return ServerProbe(url: url, info: info, observedPin: nil, isPubliclyTrusted: true)
            }
            // The home address browsers use is plain HTTP; the app signs in over the HTTPS
            // one beside it, pinning its certificate, when the server has one.
            if let secure = info.lanSecureURL, secure.scheme == "https",
               let probe = try? await Self.probe(secure, expectedPin: info.lanCertificatePin) {
                return probe
            }
            return ServerProbe(url: url, info: info, observedPin: nil, isPubliclyTrusted: false)
        }
        trust.setPolicy(expectedPin.map { .pinned($0) } ?? .trustOnFirstUse, for: host)
        let (data, response) = try await session.data(for: request)
        let info = try Self.decode(ServerInfo.self, data: data, response: response)
        return ServerProbe(url: url, info: info, observedPin: trust.lastPin(for: host), isPubliclyTrusted: false)
    }

    /// Signs in with a username and password (or redeems an invite) and saves the account.
    public static func signIn(
        probe: ServerProbe,
        username: String? = nil,
        password: String,
        totpCode: String? = nil,
        inviteCode: String? = nil,
        deviceName: String,
        store: AccountStore = AccountStore(),
    ) async throws -> AtticClient {
        if let inviteCode {
            return try await self.signIn(probe: probe, path: Endpoint.redeemInvite, store: store, body: RedeemInviteRequest(
                code: inviteCode,
                password: password,
                deviceName: deviceName,
                platform: Connection.platform,
            ))
        }
        return try await self.signIn(probe: probe, path: Endpoint.login, store: store, body: LoginRequest(
            username: username ?? "",
            password: password,
            deviceName: deviceName,
            platform: Connection.platform,
            totpCode: totpCode,
        ))
    }

    /// Signs in with the identity token from the system's Sign in with Apple sheet. `nonce`
    /// is the raw value whose SHA-256 the app put in the Apple request.
    public static func signInWithApple(
        probe: ServerProbe,
        identityToken: String,
        nonce: String,
        totpCode: String? = nil,
        deviceName: String,
        store: AccountStore = AccountStore(),
    ) async throws -> AtticClient {
        try await self.signIn(probe: probe, path: Endpoint.signInWithApple, store: store, body: AppleSignInRequest(
            identityToken: identityToken,
            nonce: nonce,
            deviceName: deviceName,
            platform: Connection.platform,
            totpCode: totpCode,
        ))
    }

    /// Trades the code from a browser sign-in (Google) for tokens, proving with the PKCE
    /// verifier that this app started it.
    public static func exchangeCode(
        probe: ServerProbe,
        code: String,
        codeVerifier: String,
        totpCode: String? = nil,
        deviceName: String,
        store: AccountStore = AccountStore(),
    ) async throws -> AtticClient {
        try await self.signIn(probe: probe, path: Endpoint.exchangeCode, store: store, body: ExchangeCodeRequest(
            code: code,
            codeVerifier: codeVerifier,
            deviceName: deviceName,
            platform: Connection.platform,
            totpCode: totpCode,
        ))
    }

    /// Posts a sign-in request and saves the account it returns.
    private static func signIn(probe: ServerProbe, path: String, store: AccountStore, body: some Encodable) async throws -> AtticClient {
        let trust = TrustDelegate()
        let host = probe.url.host() ?? ""
        let root = probe.info.lanRootCertificate
        let pin = probe.isPubliclyTrusted ? nil : (root.flatMap(CertificateTrust.pin(ofDER:)) ?? probe.info.lanCertificatePin ?? probe.observedPin)
        let policy: CertificateTrust.Policy = probe.isPubliclyTrusted ? .system : (root.map { .anchored($0) } ?? pin.map { .pinned($0) } ?? .system)
        trust.setPolicy(policy, for: host)
        let session = URLSession(configuration: .ephemeral, delegate: trust, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }

        var request = URLRequest(url: probe.url.appending(path: path))
        request.httpBody = try AtticJSON.makeEncoder().encode(body)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let (data, response) = try await session.data(for: request)
        let tokens = try Self.decode(TokenResponse.self, data: data, response: response)

        let info = probe.info
        // The address used to sign in is the home one unless it's publicly trusted.
        let lan = probe.isPubliclyTrusted ? info.lanURL : probe.url
        let remote = probe.isPubliclyTrusted ? (info.remoteURL ?? probe.url) : info.remoteURL
        let account = ServerAccount(
            serverID: info.serverID,
            serverName: info.name,
            lanURL: lan,
            remoteURL: remote,
            certificatePin: pin,
            deviceID: tokens.deviceID,
            user: tokens.user,
            homeWebURL: info.lanURL,
            rootCertificate: root,
        )
        try store.setRefreshToken(tokens.refreshToken)
        try store.save(account)
        return AtticClient(account: account, store: store, initialTokens: tokens)
    }

    /// Signs this device out on the server and forgets the account.
    public func signOut() async {
        if let token = self.store.refreshToken {
            _ = try? await self.send("POST", Endpoint.logout, body: RefreshRequest(refreshToken: token), authenticated: true)
        }
        await self.forget()
    }

    /// Forgets the account on this device without telling the server, for when the
    /// server no longer accepts this device or isn't the same server any more.
    public func forget() async {
        await self.tokens.clear()
        self.store.signOut()
    }

    // MARK: Requests

    static func decode<T: Decodable>(_: T.Type, data: Data, response: URLResponse) throws -> T {
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else { throw Self.error(data: data, status: status) }
        do {
            return try AtticJSON.makeDecoder().decode(T.self, from: data)
        } catch {
            throw AtticClientError.invalidResponse(status: status)
        }
    }

    static func error(data: Data, status: Int) -> AtticClientError {
        if let body = try? AtticJSON.makeDecoder().decode(APIErrorBody.self, from: data) {
            return .api(body.error, reason: body.reason, item: body.item, status: status)
        }
        return .invalidResponse(status: status)
    }

    /// Refreshes over the current route, and once more over a fresh one if that address
    /// stopped answering (the device left home since it was picked). The server still takes
    /// the previous token when its answer was lost, so asking again is safe.
    private func refresh(_ token: String) async throws -> TokenResponse {
        do {
            return try await self.refreshOnce(token)
        } catch let error as URLError where error.code != .cancelled {
            await self.connection.invalidate()
            return try await self.refreshOnce(token)
        }
    }

    private func refreshOnce(_ token: String) async throws -> TokenResponse {
        let base = try await self.connection.baseURL()
        var request = URLRequest(url: base.appending(path: Endpoint.refresh))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try AtticJSON.makeEncoder().encode(RefreshRequest(refreshToken: token))
        let (data, response) = try await self.connection.session.data(for: request)
        do {
            let tokens = try Self.decode(TokenResponse.self, data: data, response: response)
            await self.connection.setUser(tokens.user)
            return tokens
        } catch let error as AtticClientError where error.code == .notAuthenticated {
            // Revoked from Account › Devices, or the account was turned off.
            throw AtticClientError.notSignedIn
        }
    }

    /// Builds and sends a request on the current route. A failed connection re-probes the
    /// route and tries once more; an expired token refreshes and tries once more.
    func perform(_ build: @Sendable (URL) throws -> URLRequest, authenticated: Bool = true) async throws -> (Data, HTTPURLResponse) {
        var attempt = 0
        var refreshed = false
        var serverRetries = 0
        while true {
            attempt += 1
            let base = try await self.connection.baseURL()
            var request = try build(base)
            if authenticated {
                let token = try await self.tokens.token { [unowned self] in try await self.refresh($0) }
                request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            }
            do {
                let (data, response) = try await self.connection.session.data(for: request)
                guard let http = response as? HTTPURLResponse else { throw AtticClientError.invalidResponse(status: 0) }
                if http.statusCode == 401, authenticated, !refreshed {
                    refreshed = true
                    _ = try await self.tokens.forceRefresh { [unowned self] in try await self.refresh($0) }
                    continue
                }
                if Self.isTransient(http.statusCode), serverRetries < Self.serverRetryDelays.count {
                    try await Task.sleep(for: Self.serverRetryDelays[serverRetries])
                    serverRetries += 1
                    continue
                }
                return (data, http)
            } catch let error as URLError where attempt < 2 && error.code != .cancelled {
                await self.connection.invalidate()
            }
        }
    }

    /// A server error that rolled back, or a proxy whose server didn't answer: safe to send
    /// again. Retried here after a short wait, instead of failing back to Finder, which
    /// shows "couldn't connect" and waits much longer before trying again.
    static func isTransient(_ status: Int) -> Bool {
        status == 500 || status == 502 || status == 503
    }

    static let serverRetryDelays: [Duration] = [.milliseconds(300), .seconds(1), .seconds(3)]

    @discardableResult
    func send(_ method: String, _ path: String, query: [URLQueryItem] = [], body: (some Encodable & Sendable)? = String?.none,
              authenticated: Bool = true, timeout: TimeInterval? = nil) async throws -> Data
    {
        let encoded = try body.map { try AtticJSON.makeEncoder().encode($0) }
        let (data, response) = try await self.perform({ base in
            var url = base.appending(path: path)
            if !query.isEmpty { url.append(queryItems: query) }
            var request = URLRequest(url: url)
            request.httpMethod = method
            if let timeout { request.timeoutInterval = timeout }
            if let encoded {
                request.httpBody = encoded
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            }
            return request
        }, authenticated: authenticated)
        guard (200..<300).contains(response.statusCode) else { throw Self.error(data: data, status: response.statusCode) }
        return data
    }

    func get<T: Decodable>(_: T.Type, _ path: String, query: [URLQueryItem] = [], timeout: TimeInterval? = nil) async throws -> T {
        let data = try await self.send("GET", path, query: query, timeout: timeout)
        return try AtticJSON.makeDecoder().decode(T.self, from: data)
    }

    func call<T: Decodable>(_ method: String, _ path: String, body: (some Encodable & Sendable)? = String?.none,
                            timeout: TimeInterval? = nil) async throws -> T
    {
        let data = try await self.send(method, path, body: body, timeout: timeout)
        return try AtticJSON.makeDecoder().decode(T.self, from: data)
    }

    // MARK: Account

    public func serverInfo() async throws -> ServerInfo {
        let info = try await self.get(ServerInfo.self, Endpoint.serverInfo)
        await self.connection.adopt(info, over: self.connection.currentRoute())
        return info
    }

    public func me() async throws -> UserDTO {
        let user = try await self.get(UserDTO.self, Endpoint.me)
        await self.connection.setUser(user)
        return user
    }

    // MARK: Google and Apple

    /// The Google and Apple accounts connected to this one.
    public func identities() async throws -> [IdentityDTO] {
        try await self.get([IdentityDTO].self, Endpoint.myIdentities)
    }

    public func linkApple(identityToken: String, nonce: String) async throws -> IdentityDTO {
        try await self.call("POST", Endpoint.linkApple, body: LinkAppleRequest(identityToken: identityToken, nonce: nonce))
    }

    /// An address to open in a browser sheet that connects a Google account.
    public func googleLinkStart() async throws -> URL {
        let start: BrowserSignInStart = try await self.call("POST", Endpoint.linkGoogleStart, body: String?.none)
        return start.url
    }

    public func removeIdentity(_ id: UUID) async throws {
        try await self.send("DELETE", Endpoint.myIdentity(id))
    }

    public func devices() async throws -> [DeviceDTO] {
        try await self.get([DeviceDTO].self, Endpoint.myDevices)
    }

    public func signOutDevice(_ id: UUID) async throws {
        try await self.send("DELETE", Endpoint.myDevice(id))
    }

    // MARK: Tree

    public func item(_ id: UUID) async throws -> ItemDTO {
        try await self.get(ItemDTO.self, Endpoint.item(id))
    }

    public func children(of id: UUID, cursor: String? = nil, limit: Int = 500) async throws -> ChildrenPage {
        var query = [URLQueryItem(name: "limit", value: String(limit))]
        if let cursor { query.append(URLQueryItem(name: "cursor", value: cursor)) }
        return try await self.get(ChildrenPage.self, Endpoint.children(id), query: query)
    }

    public func createFolder(named name: String, in parent: UUID) async throws -> ItemDTO {
        try await self.call("POST", Endpoint.items, body: CreateFolderRequest(parentID: parent, name: name))
    }

    public func update(_ id: UUID, _ request: UpdateItemRequest) async throws -> ItemDTO {
        try await self.call("PATCH", Endpoint.item(id), body: request)
    }

    /// Moves an item to the trash. With the file's content version, the server refuses if
    /// it changed since, so a delete never discards an edit this device hasn't seen.
    public func delete(_ id: UUID, baseContentVersion: Int64? = nil) async throws {
        let query = baseContentVersion.map { [URLQueryItem(name: "baseVersion", value: String($0))] } ?? []
        try await self.send("DELETE", Endpoint.item(id), query: query)
    }

    public func search(_ text: String) async throws -> [ItemDTO] {
        try await self.get([ItemDTO].self, Endpoint.search, query: [URLQueryItem(name: "q", value: text)])
    }

    public func versions(of id: UUID) async throws -> [VersionDTO] {
        try await self.get([VersionDTO].self, Endpoint.versions(id))
    }

    public func restoreVersion(_ version: Int64, of id: UUID) async throws -> ItemDTO {
        try await self.call("POST", Endpoint.restoreVersion(id, version))
    }

    public func trash() async throws -> [TrashEntryDTO] {
        try await self.get([TrashEntryDTO].self, Endpoint.trash)
    }

    public func restoreFromTrash(_ id: UUID) async throws -> ItemDTO {
        try await self.call("POST", Endpoint.restoreTrash(id))
    }

    // MARK: Recovery

    /// What was deleted from a folder and is still in the trash, newest first.
    public func deletedItems(in folderID: UUID) async throws -> [TrashEntryDTO] {
        try await self.get([TrashEntryDTO].self, Endpoint.deletedItems(folderID))
    }

    /// Works out (`dryRun`) or makes the changes that put a folder back as it was at `date`.
    public func rewind(_ folderID: UUID, to date: Date, dryRun: Bool) async throws -> RewindPlan {
        try await self.call("POST", Endpoint.rewind(folderID), body: RewindRequest(date: date, dryRun: dryRun))
    }

    // MARK: Thumbnails

    /// A JPEG of the file at most `size` pixels a side, or nil when the server has none
    /// to draw (not a photo, video, PDF or song, or a server without thumbnails).
    public func thumbnail(of id: UUID, version: Int64, size: ThumbnailSize = .small) async throws -> Data? {
        let (data, response) = try await self.perform { base in
            var url = base.appending(path: Endpoint.thumbnail(id))
            url.append(queryItems: [URLQueryItem(name: "size", value: size.rawValue), URLQueryItem(name: "v", value: String(version))])
            return URLRequest(url: url)
        }
        if response.statusCode == 404 { return nil }
        guard (200..<300).contains(response.statusCode) else { throw Self.error(data: data, status: response.statusCode) }
        return data
    }

    // MARK: Sync

    /// The current anchor, without any changes: where a new device starts.
    public func currentAnchor() async throws -> Int64 {
        try await self.get(ChangesResponse.self, Endpoint.changes).anchor
    }

    public func changes(since anchor: Int64, limit: Int = 500) async throws -> ChangesResponse {
        try await self.get(ChangesResponse.self, Endpoint.changes, query: [
            URLQueryItem(name: "since", value: String(anchor)),
            URLQueryItem(name: "limit", value: String(limit)),
        ])
    }

    /// Waits up to `timeout` seconds for anything newer than `anchor`.
    ///
    /// The server sends nothing while it waits, so the request outlasts the session's
    /// 30-second idle limit, or every quiet wait would fail as a timeout.
    public func waitForChanges(since anchor: Int64, timeout: Int = 50) async throws -> ChangesWaitResponse {
        try await self.get(ChangesWaitResponse.self, Endpoint.changesWait, query: [
            URLQueryItem(name: "since", value: String(anchor)),
            URLQueryItem(name: "timeout", value: String(timeout)),
        ], timeout: TimeInterval(timeout + 20))
    }

    // MARK: Content

    /// Downloads a file's current content to a temporary file the caller moves.
    public func download(_ id: UUID, version: Int64? = nil, progress: Progress? = nil) async throws -> (URL, contentVersion: Int64?) {
        let path = version.map { Endpoint.versionContent(id, $0) } ?? Endpoint.content(id)
        var refreshed = false
        var serverRetries = 0
        while true {
            let base = try await self.connection.baseURL()
            var request = URLRequest(url: base.appending(path: path))
            let token = try await self.tokens.token { [unowned self] in try await self.refresh($0) }
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            let delegate = progress.map(DownloadProgress.init)
            let (url, response): (URL, URLResponse)
            do {
                (url, response) = try await self.connection.session.download(for: request, delegate: delegate)
            } catch is URLError {
                await self.connection.invalidate()
                throw AtticClientError.offline
            }
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if status == 401, !refreshed {
                refreshed = true
                _ = try await self.tokens.forceRefresh { [unowned self] in try await self.refresh($0) }
                continue
            }
            if Self.isTransient(status), serverRetries < Self.serverRetryDelays.count {
                try? FileManager.default.removeItem(at: url)
                try await Task.sleep(for: Self.serverRetryDelays[serverRetries])
                serverRetries += 1
                continue
            }
            guard status == 200 else {
                let data = (try? Data(contentsOf: url)) ?? Data()
                throw Self.error(data: data, status: status)
            }
            let header = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "X-Attic-Content-Version")
            return (url, header.flatMap { Int64($0) })
        }
    }

    /// Uploads a file in chunks. A session for the same item, size and hash is resumed
    /// from where it stopped, so a dropped connection only re-sends the chunk in flight.
    public func upload(
        _ file: URL,
        replacing itemID: UUID? = nil,
        baseContentVersion: Int64? = nil,
        parentID: UUID? = nil,
        name: String? = nil,
        progress: Progress? = nil,
    ) async throws -> ItemDTO {
        let size = try Int64(file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0)
        let hash = try Self.sha256(of: file)
        let request = CreateUploadRequest(
            itemID: itemID,
            parentID: itemID == nil ? parentID : nil,
            name: itemID == nil ? name : nil,
            size: size,
            sha256: hash,
            baseContentVersion: baseContentVersion,
        )
        let resumeKey = "upload.\(itemID?.uuidString ?? "\(parentID?.uuidString ?? "")/\(name ?? "")").\(hash)"
        var session: UploadSessionDTO?
        if let saved = AppGroup.defaults.string(forKey: resumeKey).flatMap(UUID.init(uuidString:)) {
            session = try? await self.get(UploadSessionDTO.self, Endpoint.upload(saved))
        }
        if session == nil {
            session = try await self.call("POST", Endpoint.uploads, body: request)
            AppGroup.defaults.set(session?.id.uuidString, forKey: resumeKey)
        }
        guard let session else { throw AtticClientError.invalidResponse(status: 0) }
        progress?.totalUnitCount = max(size, 1)

        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        let received = Set(session.receivedChunks)
        for index in 0..<session.chunkCount {
            try Task.checkCancellation()
            let offset = UInt64(index) * UInt64(session.chunkSize)
            let length = Int(min(Int64(session.chunkSize), size - Int64(offset)))
            if received.contains(index) {
                progress?.completedUnitCount += Int64(length)
                continue
            }
            try handle.seek(toOffset: offset)
            let chunk = try handle.read(upToCount: length) ?? Data()
            let (data, response) = try await self.perform { base in
                var request = URLRequest(url: base.appending(path: Endpoint.uploadChunk(session.id, index)))
                request.httpMethod = "PUT"
                request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
                request.httpBody = chunk
                return request
            }
            guard (200..<300).contains(response.statusCode) else { throw Self.error(data: data, status: response.statusCode) }
            progress?.completedUnitCount += Int64(length)
        }
        do {
            let item = try await self.commit(session.id, hash: hash, itemID: itemID, parentID: parentID, name: name)
            AppGroup.defaults.removeObject(forKey: resumeKey)
            return item
        } catch let error as AtticClientError where error.status.map({ (400..<500).contains($0) }) == true && error.code != .notAuthenticated {
            // Refused for good: another try starts a new session.
            AppGroup.defaults.removeObject(forKey: resumeKey)
            throw error
        }
    }

    /// How long a commit may take: the server reads the whole file again to check it, and
    /// sends nothing until it's done.
    static let commitTimeout: TimeInterval = 600

    /// Finishes an upload. The commit can succeed with its answer lost (a network change, or
    /// Cloudflare giving up after 100 seconds), and asking again then looks like a conflict
    /// with this very upload. So before believing one, it checks whether what's on the server
    /// is already this content.
    private func commit(_ session: UUID, hash: String, itemID: UUID?, parentID: UUID?, name: String?) async throws -> ItemDTO {
        var attempt = 0
        while true {
            attempt += 1
            do {
                return try await self.call("POST", Endpoint.commitUpload(session), timeout: Self.commitTimeout)
            } catch let error as AtticClientError {
                if error.status == 504 || error.status == 524, attempt < 10 { continue }
                let current: ItemDTO?
                switch (error, error.code) {
                case let (.api(_, _, item?, _), .versionConflict), let (.api(_, _, item?, _), .nameTaken):
                    current = item
                case (_, .versionConflict), (_, .nameTaken), (_, .notFound):
                    if let itemID {
                        current = try await self.item(itemID)
                    } else if let parentID, let name {
                        current = try await self.child(named: name, in: parentID)
                    } else {
                        current = nil
                    }
                default:
                    throw error
                }
                if let current, current.kind == .file, current.contentHash == hash { return current }
                // The session is gone but its destination isn't: worth another upload.
                if error.code == .notFound { throw AtticClientError.invalidResponse(status: 404) }
                throw error
            }
        }
    }

    /// The item with this name in a folder, if there is one.
    public func child(named name: String, in parent: UUID) async throws -> ItemDTO? {
        var cursor: String?
        repeat {
            let page = try await self.children(of: parent, cursor: cursor)
            if let match = page.items.first(where: { $0.name == name }) { return match }
            cursor = page.nextCursor
        } while cursor != nil
        return nil
    }

    static func sha256(of file: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let data = try handle.read(upToCount: 1 << 20), !data.isEmpty {
            hasher.update(data: data)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

/// Reports a download's bytes to a `Progress` the File Provider shows in Finder.
///
/// It watches the task's own counters: `URLSession.download(for:delegate:)` never calls
/// `didWriteData`, so a delegate relying on that shows nothing until the file is done.
final class DownloadProgress: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    let progress: Progress
    private let lock = NSLock()
    private var observation: NSKeyValueObservation?

    init(_ progress: Progress) {
        self.progress = progress
    }

    func urlSession(_: URLSession, didCreateTask task: URLSessionTask) {
        let progress = self.progress
        let observation = task.observe(\.countOfBytesReceived) { task, _ in
            let expected = task.countOfBytesExpectedToReceive
            // Not an error's few bytes, which would look like a finished download.
            guard expected > 0, (task.response as? HTTPURLResponse)?.statusCode == 200 else { return }
            if progress.totalUnitCount != expected { progress.totalUnitCount = expected }
            progress.completedUnitCount = task.countOfBytesReceived
        }
        self.lock.withLock { self.observation = observation }
    }
}
