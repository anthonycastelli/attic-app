import Foundation

/// How fast bytes are moving, for the time left: the average over the last few seconds.
///
/// Uploads report a chunk at a time and Wi-Fi comes and goes, so the speed of the last
/// second alone would make the time left jump around. It measures from one change to
/// another, and always across a few of them, so chunks slower than the window work too.
struct TransferMeter: Sendable {
    static let window: TimeInterval = 15
    /// Less than this says nothing yet.
    static let minimumSpan: TimeInterval = 3
    private static let minimumSamples = 3

    /// When the count changed, and to what.
    private var samples: [(at: Date, bytes: Int64)] = []

    mutating func add(_ bytes: Int64, at now: Date) {
        if let last = self.samples.last {
            guard bytes != last.bytes else { return }
            // Started over (a retry, or a failed file leaving the totals).
            if bytes < last.bytes { self.samples.removeAll() }
        }
        self.samples.append((now, bytes))
        while self.samples.count > Self.minimumSamples, now.timeIntervalSince(self.samples[0].at) > Self.window {
            self.samples.removeFirst()
        }
    }

    /// Nil at the start, and once nothing has moved for much longer than usual.
    func bytesPerSecond(at now: Date) -> Double? {
        guard self.samples.count > 1, let first = self.samples.first, let last = self.samples.last else { return nil }
        let span = last.at.timeIntervalSince(first.at)
        guard span >= Self.minimumSpan else { return nil }
        let usualGap = span / Double(self.samples.count - 1)
        guard now.timeIntervalSince(last.at) <= max(Self.window, usualGap * 2) else { return nil }
        return Double(last.bytes - first.bytes) / span
    }

    static func timeRemaining(completed: Int64, total: Int64, bytesPerSecond: Double?) -> TimeInterval? {
        guard let bytesPerSecond, bytesPerSecond > 0, total > completed else { return nil }
        return Double(total - completed) / bytesPerSecond
    }
}

public extension TimeInterval {
    /// "2 min left", rounded so it doesn't change every second.
    var formattedTimeLeft: String {
        if self < 5 { return String(localized: "A few seconds left", bundle: .module) }
        if self >= 86400 { return String(localized: "More than a day left", bundle: .module) }
        let seconds: Int
        let units: Set<Duration.UnitsFormatStyle.Unit>
        if self <= 55 {
            seconds = Int((self / 5).rounded(.up)) * 5
            units = [.seconds]
        } else {
            seconds = Int((self / 60).rounded(.up)) * 60
            units = [.hours, .minutes]
        }
        let time = Duration.seconds(seconds).formatted(.units(allowed: units, width: .abbreviated))
        return String(localized: "\(time) left", bundle: .module)
    }
}
