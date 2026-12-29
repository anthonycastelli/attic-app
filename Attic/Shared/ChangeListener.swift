import AtticKit
import Foundation

/// Listens for changes on the server while the app runs, and signals the File Provider when
/// there are some, so they show up in Finder within a second or two. When the app isn't
/// running, the File Provider extension listens instead (`LiveUpdates`).
final class ChangeListener: @unchecked Sendable {
    private let feed: ChangeFeed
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
        self.feed = ChangeFeed(client: client)
        self.domains = domains
        self.onChanges = onChanges
        self.onNeedsSignIn = onNeedsSignIn
    }

    func start() {
        self.task?.cancel()
        self.task = Task.detached(priority: .utility) { [feed, domains, onChanges, onNeedsSignIn] in
            await feed.run {
                await domains.signalChanges()
                await onChanges()
            } onNeedsSignIn: { error in
                await onNeedsSignIn(error)
            }
        }
    }

    /// The network changed or the Mac woke up.
    func reconnect() {
        self.feed.reconnect()
    }

    func stop() {
        self.task?.cancel()
    }
}
