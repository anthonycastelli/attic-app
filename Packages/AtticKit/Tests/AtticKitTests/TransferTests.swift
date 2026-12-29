@testable import AtticKit
import Foundation
import Testing

struct TransferTests {
    private func monitor(publishes: Bool = false) -> (TransferMonitor, URL) {
        let url = FileManager.default.temporaryDirectory.appending(path: "transfers-\(UUID().uuidString).json")
        return (TransferMonitor(url: url, interval: .milliseconds(20), idleTicksBeforeReset: 1, publishes: publishes), url)
    }

    @Test func snapshotsCountFinishedAndInFlightBytes() {
        let (monitor, _) = self.monitor()
        let big = Progress(totalUnitCount: 1000)
        let small = Progress(totalUnitCount: 10)
        let done = Progress(totalUnitCount: 50)
        let bigID = monitor.begin(.upload, name: "Movie.mov", totalBytes: 1000, progress: big)
        monitor.begin(.upload, name: "README.md", totalBytes: 10, progress: small)
        let doneID = monitor.begin(.upload, name: "a.swift", totalBytes: 50, progress: done)
        big.completedUnitCount = 400
        small.completedUnitCount = 5
        done.completedUnitCount = 50
        monitor.end(doneID, succeeded: true)

        let snapshot = monitor.snapshot()
        #expect(snapshot.uploads == .init(active: 2, finished: 1, completedBytes: 455, totalBytes: 1060))
        #expect(snapshot.downloads == .init())
        #expect(snapshot.files.map(\.name) == ["Movie.mov", "README.md"])
        #expect(snapshot.files.first?.id == bigID)
        #expect(snapshot.files.first?.fraction == 0.4)

        // A failed transfer leaves without counting.
        monitor.end(bigID, succeeded: false)
        #expect(monitor.snapshot().uploads == .init(active: 1, finished: 1, completedBytes: 55, totalBytes: 60))
    }

    @Test func downloadsGetTheirNameAndSizeLater() throws {
        let (monitor, _) = self.monitor()
        let progress = Progress(totalUnitCount: 100)
        let id = monitor.begin(.download, name: nil, totalBytes: 0, progress: progress)
        // Unnamed: counted, not listed.
        #expect(monitor.snapshot().downloads.active == 1)
        #expect(monitor.snapshot().files.isEmpty)
        monitor.update(id, name: "Taxes 2025.pdf", totalBytes: 2000)
        progress.totalUnitCount = 2000
        progress.completedUnitCount = 500
        let file = try #require(monitor.snapshot().files(.download).first)
        #expect(file.name == "Taxes 2025.pdf")
        #expect(file.completedBytes == 500 && file.totalBytes == 2000)
    }

    @Test func retriedUploadsDontPassTheirSize() {
        let (monitor, _) = self.monitor()
        let progress = Progress(totalUnitCount: 100)
        monitor.begin(.upload, name: "Notes.txt", totalBytes: 100, progress: progress)
        progress.completedUnitCount = 180
        #expect(monitor.snapshot().files.first?.completedBytes == 100)
    }

    @Test func snapshotsKeepALimitedNumberOfNames() {
        let (monitor, _) = self.monitor()
        for index in 0..<(TransferMonitor.fileLimit + 5) {
            monitor.begin(.upload, name: "\(index).swift", totalBytes: Int64(index + 1), progress: Progress(totalUnitCount: 1))
        }
        let snapshot = monitor.snapshot()
        #expect(snapshot.files.count == TransferMonitor.fileLimit)
        #expect(snapshot.uploads.active == TransferMonitor.fileLimit + 5)
        #expect(snapshot.files.first?.name == "\(TransferMonitor.fileLimit + 4).swift")
    }

    @Test func idleMonitorsStartOverAndStopPublishing() {
        let (monitor, _) = self.monitor()
        let id = monitor.begin(.download, name: "x", totalBytes: 1, progress: Progress(totalUnitCount: 1))
        monitor.end(id, succeeded: true)
        // One idle tick still reports the finished file, the next stops and resets.
        #expect(monitor.tick()?.downloads.finished == 1)
        #expect(monitor.tick() == nil)
        #expect(monitor.snapshot().downloads == .init())
    }

    @Test func publishesToTheSharedFileWhileBusyAndRemovesItAfter() async throws {
        let (monitor, url) = self.monitor(publishes: true)
        let id = monitor.begin(.upload, name: "Big.zip", totalBytes: 10, progress: Progress(totalUnitCount: 10))
        var loaded: TransferSnapshot?
        for _ in 0..<100 where loaded == nil {
            try await Task.sleep(for: .milliseconds(10))
            loaded = TransferSnapshot.load(from: url)
        }
        #expect(loaded?.files.first?.name == "Big.zip")
        monitor.end(id, succeeded: true)
        for _ in 0..<100 where FileManager.default.fileExists(atPath: url.path) {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    @Test func staleSnapshotsAreIgnored() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "transfers-\(UUID().uuidString).json")
        let snapshot = TransferSnapshot(uploads: .init(active: 1), updatedAt: .now.addingTimeInterval(-60))
        try JSONEncoder().encode(snapshot).write(to: url)
        #expect(TransferSnapshot.load(from: url) == nil)
        #expect(TransferSnapshot.load(from: url, now: snapshot.updatedAt.addingTimeInterval(1)) == snapshot)
    }

    @Test func summariesPreferTheSystemsCountsAndListTheLargestFiles() throws {
        let files = (1...5).map {
            TransferSnapshot.File(direction: .upload, name: "\($0)", completedBytes: 0, totalBytes: Int64(10 * $0), startedAt: .now)
        }
        let snapshot = TransferSnapshot(files: files, uploads: .init(active: 5, finished: 2, completedBytes: 20, totalBytes: 170))
        // Without the system (iOS): the snapshot's own totals.
        let own = try #require(TransferSummary(.upload, snapshot: snapshot, system: nil))
        #expect(own.files.count == TransferSummary.rowLimit && own.moreFiles == 2)
        #expect(own.completedFiles == 2 && own.totalFiles == 7 && own.remainingFiles == 5)
        #expect(abs(own.fraction - 20.0 / 170) < 0.0001)
        // With it (Mac): its bytes and file counts, which include queued files.
        let system = TransferSummary.System(completedBytes: 500, totalBytes: 4000, completedFiles: 100, totalFiles: 412, estimatedTimeRemaining: 60)
        let mixed = try #require(TransferSummary(.upload, snapshot: snapshot, system: system))
        #expect(mixed.totalBytes == 4000 && mixed.remainingFiles == 312 && mixed.estimatedTimeRemaining == 60)
        #expect(mixed.files.count == TransferSummary.rowLimit)
        // Nothing moving: no summary.
        #expect(TransferSummary(.download, snapshot: snapshot, system: nil) == nil)
    }

    @Test func timeLeftComesFromTheLastFewSeconds() throws {
        let (monitor, _) = self.monitor()
        let start = Date(timeIntervalSince1970: 1_000_000)
        let progress = Progress(totalUnitCount: 10000)
        let id = monitor.begin(.download, name: "Movie.mov", totalBytes: 10000, progress: progress, now: start)
        func tick(_ second: Int, _ bytes: Int64) throws -> TransferSnapshot {
            progress.completedUnitCount = bytes
            return try #require(monitor.tick(now: start.addingTimeInterval(TimeInterval(second))))
        }
        // Too soon to say.
        #expect(try tick(0, 0).files.first?.estimatedTimeRemaining == nil)
        #expect(try tick(1, 100).files.first?.estimatedTimeRemaining == nil)
        _ = try tick(2, 200)
        let steady = try tick(4, 400)
        #expect(steady.files.first?.estimatedTimeRemaining == 96)
        #expect(TransferSummary(.download, snapshot: steady, system: nil)?.estimatedTimeRemaining == 96)
        // Files the system still has queued count toward the time for all.
        let system = TransferSummary.System(completedBytes: 400, totalBytes: 20400, completedFiles: 0, totalFiles: 2, estimatedTimeRemaining: nil)
        #expect(TransferSummary(.download, snapshot: steady, system: system)?.estimatedTimeRemaining == 200)
        // Faster now: the slow start drops out of the average.
        for second in 5...30 { _ = try tick(second, 400 + Int64(second - 4) * 200) }
        #expect(try tick(31, 5800).files.first?.estimatedTimeRemaining == 21)
        // Stalled for the whole window: no guess.
        for second in 32...46 { _ = try tick(second, 5800) }
        #expect(try tick(47, 5800).files.first?.estimatedTimeRemaining == nil)
        monitor.end(id, succeeded: true)
        #expect(monitor.snapshot().downloads.finished == 1)
    }

    @Test func slowChunksStillGiveATime() {
        // A chunk every 20 seconds, longer than the window.
        var meter = TransferMeter()
        let start = Date(timeIntervalSince1970: 1_000_000)
        for second in 0...100 {
            meter.add(Int64(second / 20) * 8000, at: start.addingTimeInterval(TimeInterval(second)))
            let speed = meter.bytesPerSecond(at: start.addingTimeInterval(TimeInterval(second)))
            #expect(speed == (second < 20 ? nil : 400))
        }
    }

    @Test func timeLeftReadsWithoutFlickering() {
        #expect(TimeInterval(2).formattedTimeLeft == "A few seconds left")
        #expect(TimeInterval(41).formattedTimeLeft == TimeInterval(44).formattedTimeLeft)
        #expect(TimeInterval(56).formattedTimeLeft == TimeInterval(60).formattedTimeLeft)
        #expect(TimeInterval(100).formattedTimeLeft.contains("2") && TimeInterval(100).formattedTimeLeft.hasSuffix("left"))
        #expect(TimeInterval(5400).formattedTimeLeft.contains("30"))
        #expect(TimeInterval(100_000).formattedTimeLeft == "More than a day left")
    }
}
