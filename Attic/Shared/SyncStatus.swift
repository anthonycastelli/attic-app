import AtticKit
import FileProvider
import Foundation
import Observation

/// What the menu bar shows about transfers: uploads and downloads in flight (the system's
/// overall progress plus the File Provider's own list of files), the recent activity log,
/// and whether sync is paused.
@Observable
final class SyncStatus {
    /// Uploads, then downloads; only the directions with files moving.
    private(set) var transfers: [TransferSummary] = []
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
        let snapshot = TransferSnapshot.load()
        let manager = NSFileProviderManager(for: self.domains.domain)
        let up = manager.flatMap { TransferSummary.System($0.globalProgress(for: .uploading)) }
        let down = manager.flatMap { TransferSummary.System($0.globalProgress(for: .downloading)) }
        let transfers = [
            TransferSummary(.upload, snapshot: snapshot, system: up),
            TransferSummary(.download, snapshot: snapshot, system: down),
        ].compactMap(\.self)
        // Unchanged values don't redraw the menu bar window every second.
        if transfers != self.transfers { self.transfers = transfers }
    }

    func transfer(_ direction: TransferDirection) -> TransferSummary? {
        self.transfers.first { $0.direction == direction }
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
