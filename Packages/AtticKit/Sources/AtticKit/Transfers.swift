import Foundation
import Synchronization

/// Which way a file is moving.
public enum TransferDirection: String, Codable, Sendable, CaseIterable {
    case upload
    case download
}

/// The File Provider's transfers in flight, as the app shows them in Activity.
///
/// The extension and the app are separate processes. `TransferMonitor` (in the extension)
/// writes this to a small file in the app group about once a second, and only while files
/// are moving; the app reads it on its own timer. The system's `globalProgress` gives the
/// overall picture on the Mac but no file names; this adds them.
public struct TransferSnapshot: Codable, Sendable, Equatable {
    public struct File: Codable, Sendable, Hashable, Identifiable {
        public var id: UUID
        public var direction: TransferDirection
        public var name: String
        public var completedBytes: Int64
        public var totalBytes: Int64
        public var startedAt: Date
        /// Nil until it has moved for a few seconds, and while it's stalled.
        public var bytesPerSecond: Double?

        public init(
            id: UUID = UUID(), direction: TransferDirection, name: String, completedBytes: Int64, totalBytes: Int64,
            startedAt: Date, bytesPerSecond: Double? = nil,
        ) {
            self.id = id
            self.direction = direction
            self.name = name
            self.completedBytes = completedBytes
            self.totalBytes = totalBytes
            self.startedAt = startedAt
            self.bytesPerSecond = bytesPerSecond
        }

        public var estimatedTimeRemaining: TimeInterval? {
            TransferMeter.timeRemaining(completed: self.completedBytes, total: self.totalBytes, bytesPerSecond: self.bytesPerSecond)
        }

        public var fraction: Double {
            self.totalBytes > 0 ? min(Double(self.completedBytes) / Double(self.totalBytes), 1) : 0
        }
    }

    /// One direction since files started moving: those in flight plus those finished, so
    /// the overall bar moves forward instead of starting over with each file.
    public struct Totals: Codable, Sendable, Equatable {
        public var active = 0
        public var finished = 0
        public var completedBytes: Int64 = 0
        public var totalBytes: Int64 = 0
        public var bytesPerSecond: Double?

        public init(active: Int = 0, finished: Int = 0, completedBytes: Int64 = 0, totalBytes: Int64 = 0, bytesPerSecond: Double? = nil) {
            self.active = active
            self.finished = finished
            self.completedBytes = completedBytes
            self.totalBytes = totalBytes
            self.bytesPerSecond = bytesPerSecond
        }
    }

    /// In-flight files with names, largest first, at most `TransferMonitor.fileLimit`.
    public var files: [File]
    public var uploads: Totals
    public var downloads: Totals
    public var updatedAt: Date

    public init(files: [File] = [], uploads: Totals = Totals(), downloads: Totals = Totals(), updatedAt: Date = .now) {
        self.files = files
        self.uploads = uploads
        self.downloads = downloads
        self.updatedAt = updatedAt
    }

    public func totals(_ direction: TransferDirection) -> Totals {
        direction == .upload ? self.uploads : self.downloads
    }

    public func files(_ direction: TransferDirection) -> [File] {
        self.files.filter { $0.direction == direction }
    }

    // MARK: The shared file

    public static var defaultURL: URL {
        AppGroup.containerURL.appending(path: "transfers.json")
    }

    /// A snapshot older than this is from an extension that stopped (or was killed)
    /// mid-transfer: a running one rewrites it every second.
    public static let maxAge: TimeInterval = 5

    /// The current snapshot, or nil when nothing is moving.
    public static func load(from url: URL = Self.defaultURL, now: Date = .now) -> TransferSnapshot? {
        guard let data = try? Data(contentsOf: url),
              let snapshot = try? JSONDecoder().decode(TransferSnapshot.self, from: data),
              now.timeIntervalSince(snapshot.updatedAt) < Self.maxAge
        else { return nil }
        return snapshot
    }
}

/// Tracks the extension's uploads and downloads and publishes `TransferSnapshot`s.
///
/// Transfers report bytes to their own `Progress` as before; this only reads them, once a
/// second, while anything is in flight. So sync pays for one small file write a second,
/// however many files move, and nothing at all when idle.
public final class TransferMonitor: Sendable {
    public static let shared = TransferMonitor()

    /// Named files kept in a snapshot. The system runs only a handful of transfers at once,
    /// so this rarely cuts anything; it keeps the file small if it does.
    public static let fileLimit = 20

    private struct Active {
        var direction: TransferDirection
        var name: String?
        var totalBytes: Int64
        var progress: Progress
        var startedAt: Date
        var meter = TransferMeter()

        var completedBytes: Int64 {
            // A retried upload (a conflicted copy) adds to the same progress again.
            max(0, min(self.progress.completedUnitCount, self.totalBytes))
        }
    }

    private struct Finished {
        var count = 0
        var bytes: Int64 = 0
    }

    private struct State {
        var active: [UUID: Active] = [:]
        var finished: [TransferDirection: Finished] = [:]
        /// Each direction's speed overall, across files finishing and starting.
        var meters: [TransferDirection: TransferMeter] = [:]
        var publishing = false
        var idleTicks = 0
    }

    private let state = Mutex(State())
    private let url: URL
    private let interval: Duration
    /// Seconds with nothing in flight before the totals start over and the file goes.
    private let idleTicksBeforeReset: Int
    /// Off in tests that drive `tick()` themselves.
    private let publishes: Bool

    public convenience init(url: URL = TransferSnapshot.defaultURL, interval: Duration = .seconds(1), idleTicksBeforeReset: Int = 3) {
        self.init(url: url, interval: interval, idleTicksBeforeReset: idleTicksBeforeReset, publishes: true)
    }

    init(url: URL, interval: Duration, idleTicksBeforeReset: Int, publishes: Bool) {
        self.url = url
        self.interval = interval
        self.idleTicksBeforeReset = idleTicksBeforeReset
        self.publishes = publishes
    }

    /// Starts tracking a transfer. `name` and `totalBytes` can follow with `update`, as
    /// for a download whose details arrive alongside the content.
    @discardableResult
    public func begin(_ direction: TransferDirection, name: String?, totalBytes: Int64, progress: Progress, now: Date = .now) -> UUID {
        let id = UUID()
        let startPublishing = self.state.withLock { state in
            state.active[id] = Active(direction: direction, name: name, totalBytes: max(totalBytes, 0), progress: progress, startedAt: now)
            state.idleTicks = 0
            guard self.publishes, !state.publishing else { return false }
            state.publishing = true
            return true
        }
        if startPublishing { self.startPublishing() }
        return id
    }

    public func update(_ id: UUID, name: String? = nil, totalBytes: Int64? = nil) {
        self.state.withLock { state in
            if let name { state.active[id]?.name = name }
            if let totalBytes { state.active[id]?.totalBytes = max(totalBytes, 0) }
        }
    }

    /// Stops tracking. A finished transfer counts toward the totals; a failed or
    /// cancelled one just leaves.
    public func end(_ id: UUID, succeeded: Bool) {
        self.state.withLock { state in
            guard let transfer = state.active.removeValue(forKey: id) else { return }
            if succeeded {
                state.finished[transfer.direction, default: Finished()].count += 1
                state.finished[transfer.direction, default: Finished()].bytes += transfer.totalBytes
            }
        }
    }

    /// Runs `work` as a tracked transfer.
    public func track<T>(
        _ direction: TransferDirection,
        name: String?,
        totalBytes: Int64,
        progress: Progress,
        _ work: (UUID) async throws -> T,
    ) async throws -> T {
        let id = self.begin(direction, name: name, totalBytes: totalBytes, progress: progress)
        do {
            let result = try await work(id)
            self.end(id, succeeded: true)
            return result
        } catch {
            self.end(id, succeeded: false)
            throw error
        }
    }

    /// What's in flight now, as the app will read it.
    public func snapshot(now: Date = .now) -> TransferSnapshot {
        self.state.withLock { Self.snapshot(of: $0, now: now) }
    }

    private static func snapshot(of state: State, now: Date) -> TransferSnapshot {
        var totals: [TransferDirection: TransferSnapshot.Totals] = [:]
        for direction in TransferDirection.allCases {
            let finished = state.finished[direction] ?? Finished()
            totals[direction] = TransferSnapshot.Totals(
                finished: finished.count, completedBytes: finished.bytes, totalBytes: finished.bytes,
                bytesPerSecond: state.meters[direction]?.bytesPerSecond(at: now),
            )
        }
        var files: [TransferSnapshot.File] = []
        for (id, transfer) in state.active {
            let completed = transfer.completedBytes
            totals[transfer.direction]?.active += 1
            totals[transfer.direction]?.completedBytes += completed
            totals[transfer.direction]?.totalBytes += transfer.totalBytes
            if let name = transfer.name {
                files.append(TransferSnapshot.File(
                    id: id,
                    direction: transfer.direction,
                    name: name,
                    completedBytes: completed,
                    totalBytes: transfer.totalBytes,
                    startedAt: transfer.startedAt,
                    bytesPerSecond: transfer.meter.bytesPerSecond(at: now),
                ))
            }
        }
        // Largest first: they stay longest, so the rows the app shows don't flicker.
        files.sort { ($0.totalBytes, $1.startedAt) > ($1.totalBytes, $0.startedAt) }
        return TransferSnapshot(
            files: Array(files.prefix(Self.fileLimit)),
            uploads: totals[.upload] ?? .init(),
            downloads: totals[.download] ?? .init(),
            updatedAt: now,
        )
    }

    // MARK: Publishing

    private func startPublishing() {
        Task.detached(priority: .utility) { [self] in
            while let snapshot = self.tick() {
                Self.write(snapshot, to: self.url)
                try? await Task.sleep(for: self.interval)
            }
            try? FileManager.default.removeItem(at: self.url)
        }
    }

    /// The snapshot to write now, or nil once idle long enough to stop.
    func tick(now: Date = .now) -> TransferSnapshot? {
        self.state.withLock { state in
            if state.active.isEmpty {
                state.idleTicks += 1
                if state.idleTicks > self.idleTicksBeforeReset {
                    state.finished = [:]
                    state.meters = [:]
                    state.idleTicks = 0
                    state.publishing = false
                    return nil
                }
            }
            Self.measure(&state, now: now)
            return Self.snapshot(of: state, now: now)
        }
    }

    private static func measure(_ state: inout State, now: Date) {
        var completed: [TransferDirection: Int64] = [:]
        for (id, transfer) in state.active {
            let bytes = transfer.completedBytes
            completed[transfer.direction, default: 0] += bytes
            state.active[id]?.meter.add(bytes, at: now)
        }
        for direction in TransferDirection.allCases {
            let total = (state.finished[direction]?.bytes ?? 0) + (completed[direction] ?? 0)
            state.meters[direction, default: TransferMeter()].add(total, at: now)
        }
    }

    private static func write(_ snapshot: TransferSnapshot, to url: URL) {
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        try? data.write(to: url, options: .atomic)
    }
}

/// One direction's line in Activity: "Uploading 412 files", an overall bar, and the
/// largest files in flight. Mixes the system's overall progress (Mac only, and it counts
/// files still queued) with the extension's snapshot (file names, and iOS).
public struct TransferSummary: Sendable, Equatable, Identifiable {
    public var direction: TransferDirection
    public var fraction: Double
    public var completedBytes: Int64
    public var totalBytes: Int64
    /// Files done and files in all, when known.
    public var completedFiles: Int?
    public var totalFiles: Int?
    public var estimatedTimeRemaining: TimeInterval?
    /// The files to list, at most `rowLimit`.
    public var files: [TransferSnapshot.File]
    /// Files in flight that aren't listed.
    public var moreFiles: Int

    public var id: TransferDirection { self.direction }

    public static let rowLimit = 3

    /// The system's progress, read off `NSFileProviderManager.globalProgress(for:)`.
    public struct System: Sendable, Equatable {
        public var completedBytes: Int64
        public var totalBytes: Int64
        public var completedFiles: Int?
        public var totalFiles: Int?
        public var estimatedTimeRemaining: TimeInterval?

        public init(completedBytes: Int64, totalBytes: Int64, completedFiles: Int?, totalFiles: Int?, estimatedTimeRemaining: TimeInterval?) {
            self.completedBytes = completedBytes
            self.totalBytes = totalBytes
            self.completedFiles = completedFiles
            self.totalFiles = totalFiles
            self.estimatedTimeRemaining = estimatedTimeRemaining
        }

        public init?(_ progress: Progress) {
            guard !progress.isFinished, progress.totalUnitCount > 0 else { return nil }
            self.init(
                completedBytes: progress.completedUnitCount,
                totalBytes: progress.totalUnitCount,
                completedFiles: progress.fileCompletedCount,
                totalFiles: progress.fileTotalCount,
                estimatedTimeRemaining: progress.estimatedTimeRemaining,
            )
        }
    }

    /// Nil when nothing is moving this way.
    public init?(_ direction: TransferDirection, snapshot: TransferSnapshot?, system: System?) {
        let totals = snapshot?.totals(direction) ?? .init()
        guard system != nil || totals.active > 0 else { return nil }
        self.direction = direction
        let all = snapshot?.files(direction) ?? []
        self.files = Array(all.prefix(Self.rowLimit))
        self.moreFiles = max(totals.active - self.files.count, 0)
        if let system, system.totalBytes >= totals.totalBytes {
            self.completedBytes = system.completedBytes
            self.totalBytes = system.totalBytes
            self.completedFiles = system.completedFiles ?? (system.totalFiles == nil ? nil : totals.finished)
            self.totalFiles = system.totalFiles
            self.estimatedTimeRemaining = system.estimatedTimeRemaining ?? TransferMeter.timeRemaining(
                completed: system.completedBytes, total: system.totalBytes, bytesPerSecond: totals.bytesPerSecond,
            )
        } else {
            self.completedBytes = totals.completedBytes
            self.totalBytes = totals.totalBytes
            self.completedFiles = totals.finished
            self.totalFiles = totals.finished + totals.active
            self.estimatedTimeRemaining = TransferMeter.timeRemaining(
                completed: totals.completedBytes, total: totals.totalBytes, bytesPerSecond: totals.bytesPerSecond,
            )
        }
        self.fraction = self.totalBytes > 0 ? min(Double(self.completedBytes) / Double(self.totalBytes), 1) : 0
    }

    /// Files still to go: what the status line counts.
    public var remainingFiles: Int? {
        guard let totalFiles else { return nil }
        return max(totalFiles - (self.completedFiles ?? 0), 0)
    }
}
