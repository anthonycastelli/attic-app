import AtticKit
import SwiftUI

/// A file moving right now, as a row of Recent Activity: its name and the time left, then a
/// bar and how much has moved where a finished file shows "Downloaded · 10 seconds ago". Once it finishes,
/// the File Provider logs it and the same file comes back as an ordinary activity row.
struct TransferringFileRow: View {
    let file: TransferSnapshot.File
    /// The icon column's width, to line up with the activity rows around it.
    var iconWidth: CGFloat = 16
    var spacing: CGFloat = 8

    var body: some View {
        HStack(spacing: self.spacing) {
            Image(systemName: self.file.direction == .upload ? "arrow.up.circle" : "arrow.down.circle")
                .foregroundStyle(.tint)
                .symbolEffect(.pulse, options: .repeating)
                .frame(width: self.iconWidth)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(self.file.name)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: 0)
                    if let left = self.file.estimatedTimeRemaining {
                        TimeLeftText(left.formattedTimeLeft)
                    }
                }
                HStack(spacing: 8) {
                    ProgressView(value: self.file.fraction)
                        .controlSize(.mini)
                    Text("\(self.file.completedBytes.formattedFileSize) of \(self.file.totalBytes.formattedFileSize)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .fixedSize()
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(self.file.direction == .upload ? "Uploading \(self.file.name)" : "Downloading \(self.file.name)"))
        .accessibilityValue(Text(verbatim: self.accessibilityValue))
    }

    private var accessibilityValue: String {
        [self.file.fraction.formatted(.percent.precision(.fractionLength(0))), self.file.estimatedTimeRemaining?.formattedTimeLeft]
            .compactMap(\.self).joined(separator: ", ")
    }
}

/// "2 min left", at the end of a transfer's row.
private struct TimeLeftText: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(verbatim: self.text)
            .font(.caption)
            .foregroundStyle(.secondary)
            .monospacedDigit()
            .fixedSize()
    }
}

/// Under a direction's listed files: "and 9 more uploading", for the files in flight that
/// don't get a row. A project of thousands of small files moves at once, so the list never
/// grows a row per file.
struct MoreTransfersRow: View {
    let summary: TransferSummary
    var iconWidth: CGFloat = 16
    var spacing: CGFloat = 8

    /// Nil when every file in flight has its own row.
    static func count(_ summary: TransferSummary) -> Int? {
        let count = max(summary.moreFiles, (summary.remainingFiles ?? 0) - summary.files.count)
        return count > 0 ? count : nil
    }

    var body: some View {
        if let count = Self.count(self.summary) {
            HStack(spacing: self.spacing) {
                Color.clear.frame(width: self.iconWidth, height: 1)
                Text(self.summary.direction == .upload ? "and \(count) more uploading" : "and \(count) more downloading")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                Spacer(minLength: 0)
                if let left = self.summary.estimatedTimeRemaining {
                    TimeLeftText(String(localized: "\(left.formattedTimeLeft) for all"))
                }
            }
        }
    }
}

#if DEBUG
    #Preview("Transfers") {
        let files = [
            TransferSnapshot.File(direction: .upload, name: "Kitchen remodel walkthrough.mov", completedBytes: 310_000_000, totalBytes: 712_000_000, startedAt: .now, bytesPerSecond: 3_000_000),
            TransferSnapshot.File(direction: .download, name: "WH_crystal_fallen_leaning_M_01_Break.fbx", completedBytes: 1_200_000, totalBytes: 4_000_000, startedAt: .now),
        ]
        let snapshot = TransferSnapshot(files: [files[0]], uploads: .init(active: 11, finished: 128, completedBytes: 340_000_000, totalBytes: 790_000_000, bytesPerSecond: 2_000_000))
        return VStack(alignment: .leading, spacing: 6) {
            ForEach(files) { TransferringFileRow(file: $0) }
            MoreTransfersRow(summary: TransferSummary(.upload, snapshot: snapshot, system: nil)!)
        }
        .padding(14)
        .frame(width: 320)
    }
#endif
