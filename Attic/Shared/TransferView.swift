import AtticKit
import SwiftUI

/// One direction of transfers in Activity: "Uploading 312 files", an overall bar with
/// bytes and files done, then the largest files in flight, each with its own bar.
///
/// A project of thousands of small files moves at once, so it's always one summary and a
/// few rows ("and 9 more"), never a row per file.
struct TransferView: View {
    let summary: TransferSummary

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Label(self.title, systemImage: self.summary.direction == .upload ? "arrow.up.circle" : "arrow.down.circle")
                    .font(.caption.weight(.semibold))
                Spacer()
                if let remaining = self.summary.estimatedTimeRemaining, remaining.isFinite, remaining > 0 {
                    Text("About \(Duration.seconds(remaining), format: .units(allowed: [.hours, .minutes, .seconds], width: .abbreviated, maximumUnitCount: 1)) left")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            ProgressView(value: self.summary.fraction)
                .accessibilityLabel(Text(self.title))
            Text(self.detail)
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
            if !self.summary.files.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(self.summary.files) { file in
                        FileTransferRow(file: file)
                    }
                    if self.summary.moreFiles > 0 {
                        Text("and \(self.summary.moreFiles) more")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.top, 4)
            }
        }
    }

    private var title: String {
        let count = self.summary.remainingFiles ?? 0
        // AttributedString applies the inflection ("1 file", "2 files"); String(localized:) doesn't.
        let title: AttributedString = switch (self.summary.direction, count > 0) {
        case (.upload, true): AttributedString(localized: "Uploading ^[\(count) file](inflect: true)")
        case (.upload, false): AttributedString(localized: "Uploading")
        case (.download, true): AttributedString(localized: "Downloading ^[\(count) file](inflect: true)")
        case (.download, false): AttributedString(localized: "Downloading")
        }
        return String(title.characters)
    }

    /// "301 MB of 712 MB · 128 of 412 files".
    private var detail: String {
        let bytes = String(localized: "\(self.summary.completedBytes.formattedFileSize) of \(self.summary.totalBytes.formattedFileSize)")
        guard let total = self.summary.totalFiles, total > 1 else { return bytes }
        let files = String(localized: "\(self.summary.completedFiles ?? 0) of \(total) files")
        return "\(bytes) · \(files)"
    }
}

/// A file in flight: its name, how much has moved, and a small bar.
struct FileTransferRow: View {
    let file: TransferSnapshot.File

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline) {
                Text(self.file.name)
                    .font(.callout)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
                Text("\(self.file.completedBytes.formattedFileSize) of \(self.file.totalBytes.formattedFileSize)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .layoutPriority(1)
            }
            ProgressView(value: self.file.fraction)
                .controlSize(.mini)
                .accessibilityHidden(true)
        }
        .accessibilityElement(children: .combine)
    }
}

#if DEBUG
    #Preview("Transfers") {
        let files = [
            TransferSnapshot.File(direction: .upload, name: "Kitchen remodel walkthrough.mov", completedBytes: 310_000_000, totalBytes: 712_000_000, startedAt: .now),
            TransferSnapshot.File(direction: .upload, name: "Package.resolved", completedBytes: 2000, totalBytes: 8000, startedAt: .now),
        ]
        let snapshot = TransferSnapshot(files: files, uploads: .init(active: 11, finished: 128, completedBytes: 340_000_000, totalBytes: 790_000_000))
        let system = TransferSummary.System(completedBytes: 340_000_000, totalBytes: 790_000_000, completedFiles: 128, totalFiles: 412, estimatedTimeRemaining: 95)
        let download = TransferSnapshot(files: [
            TransferSnapshot.File(direction: .download, name: "Taxes 2025.pdf", completedBytes: 1_200_000, totalBytes: 4_000_000, startedAt: .now),
        ], downloads: .init(active: 1, completedBytes: 1_200_000, totalBytes: 4_000_000))
        return VStack(alignment: .leading, spacing: 20) {
            TransferView(summary: TransferSummary(.upload, snapshot: snapshot, system: system)!)
            TransferView(summary: TransferSummary(.download, snapshot: download, system: nil)!)
        }
        .padding(14)
        .frame(width: 320)
    }
#endif
