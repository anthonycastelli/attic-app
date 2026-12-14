import AtticAPI
import AtticKit
import SwiftUI

/// What was deleted from one folder, to put back where it was.
struct DeletedItemsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let folderID: UUID
    let folderName: String
    /// Called after something is restored, so the folder reloads.
    var onRestore: () -> Void = {}

    @State private var entries: [TrashEntryDTO]?
    @State private var error: String?
    @State private var restoring: UUID?

    var body: some View {
        NavigationStack {
            List {
                ForEach(self.entries ?? []) { entry in
                    HStack(spacing: 12) {
                        Image(systemName: entry.kind == .folder ? "folder" : ItemRow.symbol(forFileNamed: entry.name))
                            .font(.title3)
                            .foregroundStyle(.secondary)
                            .frame(width: 30)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(entry.name).lineLimit(1).truncationMode(.middle)
                            Text("Deleted \(entry.deletedAt.formatted(.relative(presentation: .named)))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if self.restoring == entry.id {
                            ProgressView()
                        } else {
                            Button("Restore") { Task { await self.restore(entry) } }
                                .buttonStyle(.bordered)
                                .accessibilityLabel(Text("Restore \(entry.name)"))
                        }
                    }
                }
            }
            .overlay {
                if self.entries == nil {
                    ProgressView()
                } else if self.entries?.isEmpty == true {
                    ContentUnavailableView("Nothing Deleted", systemImage: "trash",
                                           description: Text("Nothing deleted from this folder is still in the trash."))
                }
            }
            .navigationTitle("Deleted from \(self.folderName)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { self.dismiss() } }
            }
            .task { await self.load() }
            .refreshable { await self.load() }
            .alert("Couldn't Restore", isPresented: Binding(get: { self.error != nil }, set: { if !$0 { self.error = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(self.error ?? "")
            }
        }
    }

    private func load() async {
        do {
            self.entries = try await self.model.client?.deletedItems(in: self.folderID) ?? []
        } catch {
            self.entries = self.entries ?? []
            self.error = error.localizedDescription
        }
    }

    private func restore(_ entry: TrashEntryDTO) async {
        self.restoring = entry.id
        defer { self.restoring = nil }
        do {
            _ = try await self.model.client?.restoreFromTrash(entry.id)
            withAnimation { self.entries?.removeAll { $0.id == entry.id } }
            self.onRestore()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// Puts a folder back as it was at an earlier time, after showing what would change.
struct RewindView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let folderID: UUID
    let folderName: String
    var onRewind: () -> Void = {}

    @State private var date = Date.now.addingTimeInterval(-3600)
    @State private var plan: RewindPlan?
    @State private var isWorking = false
    @State private var confirming = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    DatePicker("Put it back as it was on", selection: self.$date, in: ...Date.now)
                    HStack {
                        self.quick("An Hour Ago", -3600)
                        self.quick("Yesterday", -86400)
                        self.quick("A Week Ago", -604_800)
                    }
                    .buttonStyle(.bordered)
                    .font(.callout)
                } footer: {
                    Text("Files deleted since then come back, files edited go back to how they were, and files added since go to the trash. Today's versions are kept, so you can undo it. Renames and moves stay as they are.")
                }

                if let plan {
                    if plan.applied {
                        Section {
                            Label("\(plan.restored.count + plan.reverted.count + plan.removed.count) items put back", systemImage: "checkmark.circle.fill")
                                .foregroundStyle(.green)
                        }
                    } else if plan.isEmpty {
                        Section {
                            Text("Nothing in this folder changed since then.").foregroundStyle(.secondary)
                        }
                    }
                    self.group("Come back from the trash", plan.restored)
                    self.group("Go back to an earlier version", plan.reverted)
                    self.group("Move to the trash", plan.removed)
                    self.group("Can't be put back", plan.skipped)
                }
            }
            .navigationTitle("Rewind \(self.folderName)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(self.plan?.applied == true ? "Done" : "Cancel") { self.dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if self.isWorking {
                        ProgressView()
                    } else if let plan = self.plan, !plan.applied, !plan.isEmpty {
                        Button("Rewind") { self.confirming = true }
                    }
                }
            }
            .task(id: self.date) {
                try? await Task.sleep(for: .milliseconds(400))
                guard !Task.isCancelled else { return }
                await self.preview()
            }
            .confirmationDialog("Rewind \(self.folderName)?", isPresented: self.$confirming, titleVisibility: .visible) {
                Button("Rewind") { Task { await self.apply() } }
            } message: {
                Text("It goes back to how it was on \(self.date.formatted(date: .abbreviated, time: .shortened)).")
            }
            .alert("Couldn't Rewind", isPresented: Binding(get: { self.error != nil }, set: { if !$0 { self.error = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(self.error ?? "")
            }
        }
    }

    private func quick(_ title: LocalizedStringKey, _ offset: TimeInterval) -> some View {
        Button(title) { self.date = Date.now.addingTimeInterval(offset) }
    }

    @ViewBuilder
    private func group(_ title: LocalizedStringKey, _ entries: [RewindEntry]) -> some View {
        if !entries.isEmpty {
            Section {
                ForEach(entries.prefix(200)) { entry in
                    Label(entry.path, systemImage: entry.kind == .folder ? "folder" : ItemRow.symbol(forFileNamed: entry.path))
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                if entries.count > 200 {
                    Text("and \(entries.count - 200) more").foregroundStyle(.secondary)
                }
            } header: {
                Text("\(Text(title)) (\(entries.count))")
            }
        }
    }

    private func preview() async {
        guard self.plan?.applied != true, let client = self.model.client else { return }
        self.isWorking = true
        defer { self.isWorking = false }
        do {
            self.plan = try await client.rewind(self.folderID, to: self.date, dryRun: true)
        } catch is CancellationError {
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func apply() async {
        guard let client = self.model.client else { return }
        self.isWorking = true
        defer { self.isWorking = false }
        do {
            self.plan = try await client.rewind(self.folderID, to: self.date, dryRun: false)
            self.onRewind()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// A file's picture from the server, or its type's symbol while there's none.
struct ItemThumbnail: View {
    @Environment(AppModel.self) private var model
    let item: ItemDTO
    var side: CGFloat = 34

    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: self.side, height: self.side)
                    .clipShape(.rect(cornerRadius: self.side / 5))
            } else {
                Image(systemName: self.symbol)
                    .font(.title2)
                    .foregroundStyle(self.item.kind == .folder ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                    .frame(width: self.side)
            }
        }
        .accessibilityHidden(true)
        .task(id: self.item.contentVersion) {
            guard self.item.kind == .file, self.model.account?.supports(.thumbnails) == true,
                  ThumbnailCache.mayHaveThumbnail(self.item.name), let client = self.model.client
            else { return }
            let data = await ThumbnailCache.shared.thumbnail(for: self.item, client: client)
            self.image = data.flatMap(UIImage.init(data:))
        }
    }

    private var symbol: String {
        if self.item.kind == .folder { return self.item.isShared ? "folder.fill.badge.person.crop" : "folder.fill" }
        return ItemRow.symbol(forFileNamed: self.item.name)
    }
}

#if DEBUG
    import AtticSampleData

    #Preview("Deleted items") {
        DeletedItemsView(folderID: PreviewData.folder.id, folderName: PreviewData.folder.name)
            .environment(PreviewData.model)
    }

    #Preview("Rewind") {
        RewindView(folderID: PreviewData.folder.id, folderName: PreviewData.folder.name)
            .environment(PreviewData.model)
    }

    #Preview("Thumbnails") {
        HStack {
            ForEach(SampleData.rootChildren.prefix(4)) { item in
                ItemThumbnail(item: item)
            }
        }
        .padding()
        .environment(PreviewData.model)
    }
#endif
