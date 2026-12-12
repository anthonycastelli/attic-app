import AtticKit
import FileProvider
import Foundation
import Observation

/// What the menu bar shows about transfers: the system's progress for Attic's uploads
/// and downloads, the recent activity log, and whether sync is paused.
@Observable
final class SyncStatus {
    private(set) var uploading: Progress?
    private(set) var downloading: Progress?
    private(set) var activity: [ActivityLog.Entry] = []
    private(set) var isPaused = AppGroup.defaults.bool(forKey: "syncPaused")
    @ObservationIgnored private var timer: Timer?

    let domains: DomainManager

    init(domains: DomainManager) {
        self.domains = domains
    }

    func startUpdating() {
        self.refresh()
        self.timer?.invalidate()
        self.timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    func stopUpdating() {
        self.timer?.invalidate()
        self.timer = nil
    }

    func refresh() {
        self.activity = Array(ActivityLog.entries().prefix(5))
        guard let manager = NSFileProviderManager(for: self.domains.domain) else { return }
        let up = manager.globalProgress(for: .uploading)
        let down = manager.globalProgress(for: .downloading)
        self.uploading = up.isFinished || up.totalUnitCount == 0 ? nil : up
        self.downloading = down.isFinished || down.totalUnitCount == 0 ? nil : down
    }

    /// Pausing disconnects the domain: Finder keeps showing files, and nothing syncs
    /// until it's resumed.
    /// On iOS the Files app syncs only while it's in use, so there's nothing to pause.
    func setPaused(_ paused: Bool) async {
        #if os(macOS)
            guard let manager = NSFileProviderManager(for: self.domains.domain) else { return }
            do {
                if paused {
                    try await manager.disconnect(reason: String(localized: "Sync is paused."), options: [])
                } else {
                    try await manager.reconnect()
                }
                self.isPaused = paused
                AppGroup.defaults.set(paused, forKey: "syncPaused")
            } catch {}
        #endif
    }
}
