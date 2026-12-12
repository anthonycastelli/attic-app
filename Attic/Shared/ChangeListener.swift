import AtticKit
import Foundation

/// Long-polls the server for changes and signals the File Provider when there are some,
/// so an edit made on another device shows up in Finder within a second or two.
final class ChangeListener: @unchecked Sendable {
    let client: AtticClient
    let domains: DomainManager
    private var task: Task<Void, Never>?

    init(client: AtticClient, domains: DomainManager) {
        self.client = client
        self.domains = domains
    }

    func start() {
        self.task?.cancel()
        self.task = Task.detached(priority: .utility) { [client, domains] in
            var anchor: Int64?
            var backoff: Duration = .seconds(2)
            while !Task.isCancelled {
                do {
                    if anchor == nil { anchor = try await client.currentAnchor() }
                    let result = try await client.waitForChanges(since: anchor ?? 0)
                    if result.changed {
                        await domains.signalChanges()
                    }
                    anchor = result.anchor
                    backoff = .seconds(2)
                } catch {
                    if case AtticClientError.notSignedIn = error { return }
                    try? await Task.sleep(for: backoff)
                    backoff = min(backoff * 2, .seconds(60))
                    anchor = nil
                }
            }
        }
    }

    func stop() {
        self.task?.cancel()
    }
}
