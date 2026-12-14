import AtticKit
import Foundation

/// Long-polls the server for changes and signals the File Provider when there are some,
/// so an edit made on another device shows up in Finder within a second or two.
final class ChangeListener: @unchecked Sendable {
    let client: AtticClient
    let domains: DomainManager
    /// Told about errors only signing in again fixes; the listener stops after one.
    let onNeedsSignIn: @MainActor @Sendable (AtticClientError) async -> Void
    /// Told when something changed, after the File Provider was.
    let onChanges: @MainActor @Sendable () -> Void
    private var task: Task<Void, Never>?

    init(
        client: AtticClient, domains: DomainManager,
        onChanges: @escaping @MainActor @Sendable () -> Void = {},
        onNeedsSignIn: @escaping @MainActor @Sendable (AtticClientError) async -> Void,
    ) {
        self.client = client
        self.domains = domains
        self.onChanges = onChanges
        self.onNeedsSignIn = onNeedsSignIn
    }

    func start() {
        self.task?.cancel()
        self.task = Task.detached(priority: .utility) { [client, domains, onChanges, onNeedsSignIn] in
            var anchor: Int64?
            var backoff: Duration = .seconds(2)
            while !Task.isCancelled {
                do {
                    if anchor == nil { anchor = try await client.currentAnchor() }
                    let result = try await client.waitForChanges(since: anchor ?? 0)
                    if result.changed {
                        await domains.signalChanges()
                        await onChanges()
                    }
                    anchor = result.anchor
                    backoff = .seconds(2)
                } catch {
                    if let error = error as? AtticClientError, error.needsSignIn {
                        await onNeedsSignIn(error)
                        if error == .notSignedIn { return }
                    }
                    // The anchor stays: the next wait reports anything that changed meanwhile.
                    try? await Task.sleep(for: backoff)
                    backoff = min(backoff * 2, .seconds(60))
                }
            }
        }
    }

    func stop() {
        self.task?.cancel()
    }
}
