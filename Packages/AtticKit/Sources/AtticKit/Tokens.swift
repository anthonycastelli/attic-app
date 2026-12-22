import AtticAPI
import Foundation

/// The short-lived access token, refreshed with the rotating refresh token.
///
/// The app and the File Provider extension are separate processes sharing one refresh
/// token. Each refresh replaces it, so two processes refreshing at once would sign each
/// other out. A lock file in the app group serializes refreshes across processes, and
/// after taking it a process re-reads the Keychain: if another one rotated the token in
/// the meantime, it uses the new one.
actor Tokens {
    private let store: AccountStore
    private var accessToken: String?
    private var expiresAt: Date = .distantPast
    private var refreshing: Task<String, any Error>?

    init(store: AccountStore, initial: TokenResponse? = nil) {
        self.store = store
        if let initial {
            self.accessToken = initial.accessToken
            self.expiresAt = Date().addingTimeInterval(TimeInterval(initial.expiresIn))
        }
    }

    /// A token good for at least another minute.
    func token(refresh: @escaping @Sendable (String) async throws -> TokenResponse) async throws -> String {
        if let accessToken, self.expiresAt.timeIntervalSinceNow > 60 { return accessToken }
        return try await self.forceRefresh(refresh: refresh)
    }

    func forceRefresh(refresh: @escaping @Sendable (String) async throws -> TokenResponse) async throws -> String {
        if let refreshing { return try await refreshing.value }
        let store = self.store
        let task = Task<TokenResponse, any Error> {
            try await Self.withProcessLock(store.fileURL.deletingLastPathComponent().appending(path: "refresh.lock")) {
                // Read under the lock: another process may have just rotated it. Only a
                // token that's really gone means signed out; an unreadable Keychain throws
                // its own error and the next request tries again.
                guard let token = try store.readRefreshToken() else { throw AtticClientError.notSignedIn }
                let response: TokenResponse
                do {
                    response = try await refresh(token)
                } catch AtticClientError.notSignedIn {
                    // Refused: if someone else saved a newer token meanwhile, use that.
                    guard let latest = try store.readRefreshToken(), latest != token else { throw AtticClientError.notSignedIn }
                    response = try await refresh(latest)
                }
                try store.setRefreshToken(response.refreshToken)
                return response
            }
        }
        self.refreshing = Task { try await task.value.accessToken }
        defer { self.refreshing = nil }
        do {
            let response = try await task.value
            self.accessToken = response.accessToken
            self.expiresAt = Date().addingTimeInterval(TimeInterval(response.expiresIn))
            return response.accessToken
        } catch {
            self.accessToken = nil
            throw error
        }
    }

    func clear() {
        self.accessToken = nil
        self.expiresAt = .distantPast
    }

    /// Runs `body` holding an exclusive `flock` on a file, without blocking a thread
    /// while waiting for another process. Gives up after a minute, as if offline, so one
    /// that was suspended holding the lock can't hang this one for good.
    static func withProcessLock<T: Sendable>(_ url: URL, _ body: @Sendable () async throws -> T) async throws -> T {
        let fd = open(url.path, O_CREAT | O_RDWR, 0o600)
        guard fd >= 0 else { return try await body() }
        defer { close(fd) }
        let deadline = ContinuousClock.now + .seconds(60)
        while flock(fd, LOCK_EX | LOCK_NB) != 0 {
            guard ContinuousClock.now < deadline else { throw AtticClientError.offline }
            try await Task.sleep(for: .milliseconds(50))
        }
        defer { flock(fd, LOCK_UN) }
        return try await body()
    }
}
