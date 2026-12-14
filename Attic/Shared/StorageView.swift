import AtticAPI
import AtticKit
import SwiftUI

/// Where someone's space went, and what they could clear out: kinds of files, the trash,
/// duplicates, old videos and the largest files. From Account on iPhone and Settings on the Mac.
struct StorageView: View {
    @Environment(AppModel.self) private var model
    @State private var report: SpaceReport?
    @State private var failure: String?
    /// A file about to go to the trash, waiting for a yes.
    @State private var trashing: StorageFile?

    var body: some View {
        List {
            if let report {
                Section {
                    SpaceBar(report: report)
                        .padding(.vertical, 6)
                    ForEach(report.categories) { category in
                        LabeledContent {
                            Text(category.bytes.formattedFileSize)
                        } label: {
                            Label {
                                Text(category.kind.label)
                                Text("^[\(category.count) file](inflect: true)")
                            } icon: {
                                Image(systemName: "circle.fill").foregroundStyle(category.kind.color)
                            }
                        }
                    }
                    if report.versionsBytes > 0 {
                        LabeledContent {
                            Text(report.versionsBytes.formattedFileSize)
                        } label: {
                            Label {
                                Text("Earlier versions")
                                Text("Kept when files change, so you can go back")
                            } icon: {
                                Image(systemName: "circle.fill").foregroundStyle(SpaceBar.versionsColor)
                            }
                        }
                    }
                    if report.trashBytes > 0 {
                        LabeledContent {
                            Text(report.trashBytes.formattedFileSize)
                        } label: {
                            Label {
                                Text("Trash")
                                Text("Counts until it's emptied, on its own after 30 days")
                            } icon: {
                                Image(systemName: "circle.fill").foregroundStyle(SpaceBar.trashColor)
                            }
                        }
                    }
                } footer: {
                    Text("Everything in your own folders counts, including earlier versions and the trash. Shared folders count toward the person who owns them.")
                }

                if !report.duplicates.isEmpty {
                    Section {
                        ForEach(report.duplicates) { group in
                            DisclosureGroup {
                                ForEach(group.files) { self.row($0) }
                            } label: {
                                LabeledContent {
                                    Text("\(group.extraBytes.formattedFileSize) extra")
                                } label: {
                                    Text(group.files.first?.item.name ?? "")
                                    Text("^[\(group.files.count) copy](inflect: true) · \(group.size.formattedFileSize) each")
                                }
                            }
                        }
                    } header: {
                        Text("Duplicates")
                    } footer: {
                        Text("The same file in more than one place, \(report.duplicateBytes.formattedFileSize) in extra copies. The oldest copy is listed first.")
                    }
                }
                if !report.oldVideos.isEmpty {
                    Section {
                        ForEach(report.oldVideos) { self.row($0) }
                    } header: {
                        Text("Old Videos")
                    } footer: {
                        Text("Videos nobody has changed in over a year, largest first.")
                    }
                }
                Section("Largest Files") {
                    if report.largest.isEmpty {
                        Text("Nothing here yet.").foregroundStyle(.secondary)
                    }
                    ForEach(report.largest) { self.row($0) }
                }
            } else if let failure {
                ContentUnavailableView("Couldn't Load Storage", systemImage: "externaldrive.badge.exclamationmark", description: Text(failure))
            } else {
                ProgressView().frame(maxWidth: .infinity)
            }
        }
        .navigationTitle("Storage")
        .task { await self.load() }
        .refreshable { await self.load() }
        .confirmationDialog(
            "Move \u{201C}\(self.trashing?.item.name ?? "")\u{201D} to the trash?",
            isPresented: Binding(get: { self.trashing != nil }, set: { if !$0 { self.trashing = nil } }),
            titleVisibility: .visible,
            presenting: self.trashing,
        ) { file in
            Button("Move to Trash", role: .destructive) { Task { await self.trash(file) } }
        } message: { _ in
            Text("You can restore it from the trash for 30 days. Its space is freed once the trash is emptied.")
        }
    }

    private func row(_ file: StorageFile) -> some View {
        HStack(spacing: 12) {
            #if os(iOS)
                ItemThumbnail(item: file.item)
            #else
                Image(systemName: StorageCategory.kind(of: file.item.name).symbol)
                    .font(.title3)
                    .foregroundStyle(.secondary)
                    .frame(width: 28)
                    .accessibilityHidden(true)
            #endif
            VStack(alignment: .leading, spacing: 2) {
                Text(file.item.name).lineLimit(1).truncationMode(.middle)
                Text(file.folder.isEmpty ? String(localized: "In My Attic") : String(localized: "In \(file.folder)"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.head)
            }
            Spacer()
            Text(file.item.size.formattedFileSize)
                .font(.callout)
                .foregroundStyle(.secondary)
                .monospacedDigit()
            if file.item.capabilities.canDelete {
                #if os(macOS)
                    Button("Move to Trash", systemImage: "trash") { self.trashing = file }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                        .help("Move to Trash")
                #endif
            }
        }
        .accessibilityElement(children: .combine)
        #if os(iOS)
            .swipeActions {
                if file.item.capabilities.canDelete {
                    Button("Move to Trash", systemImage: "trash", role: .destructive) { self.trashing = file }
                }
            }
        #endif
    }

    private func load() async {
        guard let client = self.model.client else { return }
        do {
            self.report = try await client.spaceReport()
            self.failure = nil
        } catch {
            if self.report == nil { self.failure = error.localizedDescription }
        }
    }

    private func trash(_ file: StorageFile) async {
        guard let client = self.model.client else { return }
        do {
            try await client.delete(file.item.id)
            await self.load()
            await self.model.refreshAccount()
        } catch {
            self.failure = error.localizedDescription
        }
    }
}

/// One bar of what takes the space, by kind, then versions and the trash, against the quota.
struct SpaceBar: View {
    let report: SpaceReport

    static let versionsColor = Color.gray
    static let trashColor = Color.red

    private var parts: [(Color, Int64)] {
        var parts = self.report.categories.map { ($0.kind.color, $0.bytes) }
        parts.append((Self.versionsColor, self.report.versionsBytes))
        parts.append((Self.trashColor, self.report.trashBytes))
        return parts.filter { $0.1 > 0 }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(self.summary).font(.headline)
            GeometryReader { proxy in
                let whole = Double(max(self.report.quotaBytes ?? self.report.usedBytes, self.report.usedBytes, 1))
                HStack(spacing: 1) {
                    ForEach(Array(self.parts.enumerated()), id: \.offset) { _, part in
                        part.0.frame(width: max(2, proxy.size.width * Double(part.1) / whole))
                    }
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.quaternary)
                .clipShape(.capsule)
            }
            .frame(height: 12)
            .accessibilityHidden(true)
        }
        .accessibilityElement(children: .combine)
    }

    private var summary: String {
        if let quota = self.report.quotaBytes {
            String(localized: "\(self.report.usedBytes.formattedFileSize) of \(quota.formattedFileSize) used")
        } else {
            String(localized: "\(self.report.usedBytes.formattedFileSize) used")
        }
    }
}

extension StorageCategory.Kind {
    var label: LocalizedStringResource {
        switch self {
        case .photos: "Photos"
        case .videos: "Videos"
        case .music: "Music"
        case .documents: "Documents"
        case .archives: "Archives"
        case .other: "Other"
        }
    }

    var color: Color {
        switch self {
        case .photos: .blue
        case .videos: .purple
        case .music: .pink
        case .documents: .orange
        case .archives: .teal
        case .other: Color(white: 0.6)
        }
    }

    var symbol: String {
        switch self {
        case .photos: "photo"
        case .videos: "film"
        case .music: "music.note"
        case .documents: "doc.text"
        case .archives: "archivebox"
        case .other: "doc"
        }
    }
}

#if DEBUG
    #Preview {
        NavigationStack { StorageView() }
            .environment(PreviewData.model)
    }

    #Preview("Bar") {
        SpaceBar(report: SpaceReport(
            usedBytes: 120_000_000_000, quotaBytes: 200_000_000_000,
            categories: [
                StorageCategory(kind: .photos, bytes: 70_000_000_000, count: 21000),
                StorageCategory(kind: .videos, bytes: 40_000_000_000, count: 300),
                StorageCategory(kind: .documents, bytes: 6_000_000_000, count: 4000),
            ],
            versionsBytes: 3_000_000_000, trashBytes: 1_000_000_000, largest: [], duplicates: [], oldVideos: [],
        ))
        .padding()
        .frame(width: 400)
    }
#endif
