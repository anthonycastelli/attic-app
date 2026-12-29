import AtticKit
import FileProvider
#if os(macOS)
    import AppKit
#endif

/// Listens for changes on the server from the extension, so Finder and Files keep up when the
/// Attic app isn't running. On the Mac it leaves that to the app while the app is open.
final class LiveUpdates: Sendable {
    private let task: Task<Void, Never>

    init(client: AtticClient, domain: NSFileProviderDomain) {
        nonisolated(unsafe) let domain = domain
        let signal: @Sendable () async -> Void = {
            try? await NSFileProviderManager(for: domain)?.signalEnumerator(for: .workingSet)
        }
        self.task = Task.detached(priority: .utility) {
            #if os(macOS)
                var listening: Task<Void, Never>?
                defer { listening?.cancel() }
                while !Task.isCancelled {
                    if Self.appIsRunning {
                        listening?.cancel()
                        listening = nil
                    } else if listening == nil {
                        listening = Task { await ChangeFeed(client: client).run(onChanges: signal) }
                    }
                    try? await Task.sleep(for: .seconds(15), tolerance: .seconds(5))
                }
            #else
                await ChangeFeed(client: client).run(onChanges: signal)
            #endif
        }
    }

    func stop() {
        self.task.cancel()
    }

    #if os(macOS)
        /// The app this extension belongs to: `com.anthony.Attic` for `com.anthony.Attic.FileProvider`.
        private static let appIdentifier = Bundle.main.bundleIdentifier?
            .split(separator: ".").dropLast().joined(separator: ".") ?? ""

        private static var appIsRunning: Bool {
            !NSRunningApplication.runningApplications(withBundleIdentifier: self.appIdentifier).isEmpty
        }
    #endif
}
