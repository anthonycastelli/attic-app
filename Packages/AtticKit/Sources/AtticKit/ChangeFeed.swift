import AtticAPI
import Foundation
import Synchronization

/// Waits for the server to say something changed, over and over, so an edit made on another
/// device or by someone sharing a folder shows up within a second or two.
public final class ChangeFeed: Sendable {
    private let currentAnchor: @Sendable () async throws -> Int64
    private let wait: @Sendable (Int64) async throws -> ChangesWaitResponse
    /// After a failure or a new connection, so a server that keeps dropping them isn't hammered.
    private let pause: Duration

    private struct State {
        /// The request in flight, or the pause before the next one.
        var cancelStep: (@Sendable () -> Void)?
        var reconnects = false
    }

    private let state = Mutex(State())

    public convenience init(client: AtticClient) {
        self.init(currentAnchor: { try await client.currentAnchor() }, wait: { try await client.waitForChanges(since: $0) })
    }

    init(
        pause: Duration = .seconds(1),
        currentAnchor: @escaping @Sendable () async throws -> Int64,
        wait: @escaping @Sendable (Int64) async throws -> ChangesWaitResponse,
    ) {
        self.pause = pause
        self.currentAnchor = currentAnchor
        self.wait = wait
    }

    /// Runs until it's cancelled or the server stops accepting this device.
    ///
    /// `onChanges` is called for each change, and once at the start: whatever happened while
    /// nothing was listening is news too.
    public func run(
        onChanges: @Sendable () async -> Void,
        onNeedsSignIn: @Sendable (AtticClientError) async -> Void = { _ in },
    ) async {
        var anchor: Int64?
        var backoff = self.pause * 2
        while !Task.isCancelled {
            do {
                if let since = anchor {
                    let result = try await self.step { [wait] in try await wait(since) }
                    if result.changed { await onChanges() }
                    anchor = result.anchor
                } else {
                    // The anchor first: a change after it ends the first wait.
                    anchor = try await self.step { [currentAnchor] in try await currentAnchor() }
                    await onChanges()
                }
                backoff = self.pause * 2
            } catch {
                if Task.isCancelled { return }
                // The anchor stays: the next wait reports anything that changed meanwhile.
                if self.takeReconnect() {
                    try? await Task.sleep(for: self.pause)
                    continue
                }
                if let error = error as? AtticClientError, error.needsSignIn {
                    await onNeedsSignIn(error)
                    if error == .notSignedIn { return }
                }
                let delay = backoff
                try? await self.step { try await Task.sleep(for: delay) }
                _ = self.takeReconnect()
                backoff = min(backoff * 2, self.pause * 60)
            }
        }
    }

    /// Asks again on a new connection. After sleep or a change of network the request in
    /// flight may be on a dead one, which only shows when it times out, over a minute later.
    public func reconnect() {
        let cancel = self.state.withLock { state in
            guard state.cancelStep != nil else { return (@Sendable () -> Void)?.none }
            state.reconnects = true
            return state.cancelStep
        }
        cancel?()
    }

    private func takeReconnect() -> Bool {
        self.state.withLock { state in
            defer { state.reconnects = false }
            return state.reconnects
        }
    }

    /// Runs one step that `reconnect()` can cut short without ending the feed.
    private func step<T: Sendable>(_ work: @escaping @Sendable () async throws -> T) async throws -> T {
        let task = Task { try await work() }
        self.state.withLock { state in
            state.reconnects = false
            state.cancelStep = { task.cancel() }
        }
        defer { self.state.withLock { $0.cancelStep = nil } }
        return try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
    }
}
