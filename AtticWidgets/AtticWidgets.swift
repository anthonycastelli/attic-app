import AtticAPI
import AtticKit
import SwiftUI
import WidgetKit

@main
struct AtticWidgets: WidgetBundle {
    var body: some Widget {
        StorageWidget()
        RecentFilesWidget()
    }
}

/// What the widgets show: fetched from the server, or the last copy when it can't be reached.
struct AtticSnapshot: Codable {
    var displayName: String
    var usedBytes: Int64
    var totalBytes: Int64?
    var recent: [RecentFile]
    var unread: Int?
    var fetchedAt: Date

    struct RecentFile: Codable, Identifiable {
        var id: UUID
        var name: String
        var size: Int64
        var modified: Date
    }

    var fraction: Double? {
        guard let total = self.totalBytes, total > 0 else { return nil }
        return min(1, Double(self.usedBytes) / Double(total))
    }

    var leftBytes: Int64? { self.totalBytes.map { max(0, $0 - self.usedBytes) } }

    static let cacheKey = "widgetSnapshot"

    static let sample = AtticSnapshot(
        displayName: "Alex Smith", usedBytes: 120_000_000_000, totalBytes: 200_000_000_000,
        recent: [
            RecentFile(id: UUID(), name: "Lake sunset.heic", size: 3_400_000, modified: .now.addingTimeInterval(-600)),
            RecentFile(id: UUID(), name: "Taxes 2026.pdf", size: 820_000, modified: .now.addingTimeInterval(-7200)),
            RecentFile(id: UUID(), name: "Grocery list.txt", size: 2_000, modified: .now.addingTimeInterval(-86400)),
            RecentFile(id: UUID(), name: "Birthday.mov", size: 220_000_000, modified: .now.addingTimeInterval(-172_800)),
        ],
        unread: 2, fetchedAt: .now,
    )

    /// Fresh from the server, saved for next time; else the saved copy; else `nil` (signed out).
    static func load() async -> AtticSnapshot? {
        guard let client = AtticClient.restore() else { return nil }
        do {
            let user = try await client.me()
            let account = await client.account
            let recent = account.supports(.stars) ? (try? await client.recent()) ?? [] : []
            let unread = account.supports(.notifications) ? try? await client.notifications().unreadCount : nil
            let snapshot = AtticSnapshot(
                displayName: user.displayName,
                usedBytes: user.usedBytes,
                totalBytes: user.storageTotalBytes,
                recent: recent.prefix(6).map { RecentFile(id: $0.id, name: $0.name, size: $0.size, modified: $0.modifiedAt) },
                unread: unread,
                fetchedAt: .now,
            )
            if let data = try? JSONEncoder().encode(snapshot) { AppGroup.defaults.set(data, forKey: self.cacheKey) }
            return snapshot
        } catch {
            return AppGroup.defaults.data(forKey: self.cacheKey).flatMap { try? JSONDecoder().decode(AtticSnapshot.self, from: $0) }
        }
    }
}

struct AtticEntry: TimelineEntry {
    var date: Date
    /// `nil` when this device isn't signed in.
    var snapshot: AtticSnapshot?
}

struct AtticProvider: TimelineProvider {
    func placeholder(in _: Context) -> AtticEntry {
        AtticEntry(date: .now, snapshot: .sample)
    }

    func getSnapshot(in context: Context, completion: @escaping @Sendable (AtticEntry) -> Void) {
        if context.isPreview {
            completion(AtticEntry(date: .now, snapshot: .sample))
            return
        }
        Task { completion(AtticEntry(date: .now, snapshot: await AtticSnapshot.load())) }
    }

    func getTimeline(in _: Context, completion: @escaping @Sendable (Timeline<AtticEntry>) -> Void) {
        Task {
            let entry = AtticEntry(date: .now, snapshot: await AtticSnapshot.load())
            completion(Timeline(entries: [entry], policy: .after(.now.addingTimeInterval(30 * 60))))
        }
    }
}

// MARK: - Storage

struct StorageWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "com.anthony.Attic.storage", provider: AtticProvider()) { entry in
            StorageWidgetView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Attic Storage")
        .description("How much space you've used, and how much is left.")
        #if os(iOS)
            .supportedFamilies([.systemSmall, .accessoryCircular, .accessoryRectangular])
        #else
            .supportedFamilies([.systemSmall])
        #endif
    }
}

struct StorageWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: AtticEntry

    var body: some View {
        if let snapshot = self.entry.snapshot {
            switch self.family {
            case .accessoryCircular:
                Gauge(value: snapshot.fraction ?? 0) {
                    Image(systemName: "externaldrive")
                } currentValueLabel: {
                    Text(snapshot.fraction.map { $0.formatted(.percent.precision(.fractionLength(0))) } ?? "—")
                }
                .gaugeStyle(.accessoryCircularCapacity)
            case .accessoryRectangular:
                VStack(alignment: .leading) {
                    Text("Attic").font(.headline)
                    Text(self.leftLine(snapshot))
                    if let fraction = snapshot.fraction { ProgressView(value: fraction) }
                }
            default:
                VStack(alignment: .leading, spacing: 6) {
                    Label("Attic", systemImage: "externaldrive.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tint)
                    Spacer(minLength: 0)
                    if let left = snapshot.leftBytes {
                        Text(left.formattedFileSize)
                            .font(.title2.weight(.semibold))
                            .minimumScaleFactor(0.6)
                        Text("left").font(.caption).foregroundStyle(.secondary)
                    } else {
                        Text(snapshot.usedBytes.formattedFileSize).font(.title2.weight(.semibold))
                        Text("used").font(.caption).foregroundStyle(.secondary)
                    }
                    if let fraction = snapshot.fraction {
                        ProgressView(value: fraction)
                            .tint(fraction > 0.9 ? .red : fraction > 0.75 ? .orange : .accentColor)
                    }
                    if let total = snapshot.totalBytes {
                        Text("\(snapshot.usedBytes.formattedFileSize) of \(total.formattedFileSize)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            }
        } else {
            SignedOutView()
        }
    }

    private func leftLine(_ snapshot: AtticSnapshot) -> String {
        if let left = snapshot.leftBytes {
            String(localized: "\(left.formattedFileSize) left")
        } else {
            String(localized: "\(snapshot.usedBytes.formattedFileSize) used")
        }
    }
}

// MARK: - Recent files

struct RecentFilesWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "com.anthony.Attic.recent", provider: AtticProvider()) { entry in
            RecentFilesView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Recent in Attic")
        .description("Files that changed most recently, yours and in folders shared with you.")
        .supportedFamilies([.systemMedium, .systemLarge])
    }
}

struct RecentFilesView: View {
    @Environment(\.widgetFamily) private var family
    let entry: AtticEntry

    var body: some View {
        if let snapshot = self.entry.snapshot {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label("Recent", systemImage: "clock").font(.caption.weight(.semibold)).foregroundStyle(.tint)
                    Spacer()
                    if let unread = snapshot.unread, unread > 0 {
                        Label("^[\(unread) new](inflect: true)", systemImage: "bell.badge")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                if snapshot.recent.isEmpty {
                    Spacer()
                    Text("Files you and others change show up here.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                } else {
                    ForEach(snapshot.recent.prefix(self.family == .systemLarge ? 6 : 3)) { file in
                        HStack(spacing: 10) {
                            Image(systemName: Self.symbol(file.name))
                                .foregroundStyle(.secondary)
                                .frame(width: 20)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(file.name).font(.subheadline).lineLimit(1).truncationMode(.middle)
                                Text("\(file.size.formattedFileSize) · \(file.modified, style: .relative) ago")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    Spacer(minLength: 0)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else {
            SignedOutView()
        }
    }

    static func symbol(_ name: String) -> String {
        switch StorageCategory.kind(of: name) {
        case .photos: "photo"
        case .videos: "film"
        case .music: "music.note"
        case .documents: "doc.text"
        case .archives: "archivebox"
        case .other: "doc"
        }
    }
}

struct SignedOutView: View {
    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: "externaldrive.badge.person.crop")
                .font(.title2)
                .foregroundStyle(.secondary)
            Text("Sign in to Attic").font(.caption)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

#if DEBUG
    #Preview("Storage", as: .systemSmall) {
        StorageWidget()
    } timeline: {
        AtticEntry(date: .now, snapshot: .sample)
        AtticEntry(date: .now, snapshot: nil)
    }

    #Preview("Recent", as: .systemMedium) {
        RecentFilesWidget()
    } timeline: {
        AtticEntry(date: .now, snapshot: .sample)
    }
#endif
