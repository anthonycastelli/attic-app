import AtticAPI
import AtticKit
import QuickLook
import SwiftUI
import UniformTypeIdentifiers

/// The Files tab: recent files, and the person's Attic as a folder list. Search has its
/// own tab, the separate button at the end of the tab bar.
struct FilesTab: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        NavigationStack {
            if let root = self.model.account?.rootItemID {
                FolderView(folderID: root, title: String(localized: "Files"), showsRecents: true)
            } else {
                ContentUnavailableView("No Attic Folder", systemImage: "folder.badge.questionmark",
                                       description: Text("Your account has no top folder yet."))
            }
        }
    }
}

/// One folder's contents, with Quick Look, uploads and the item menu. The Search tab uses
/// it too, searching the whole Attic, so results open and share the same way.
@MainActor
@Observable
final class FolderModel {
    let folderID: UUID
    var items: [ItemDTO] = []
    var results: [ItemDTO]?
    var isLoading = false
    var error: String?
    /// Whether the error is one only signing in again fixes.
    var needsSignIn = false
    var uploads: [String: Double] = [:]

    init(folderID: UUID) {
        self.folderID = folderID
    }

    func load(_ client: AtticClient?) async {
        guard let client else { return }
        self.isLoading = true
        defer { self.isLoading = false }
        do {
            var all: [ItemDTO] = []
            var cursor: String?
            repeat {
                let page = try await client.children(of: self.folderID, cursor: cursor)
                all += page.items
                cursor = page.nextCursor
            } while cursor != nil
            self.items = all.sorted { ($0.kind == .folder ? 0 : 1, $0.name.lowercased()) < ($1.kind == .folder ? 0 : 1, $1.name.lowercased()) }
            self.error = nil
            self.needsSignIn = false
        } catch {
            self.error = error.localizedDescription
            self.needsSignIn = AtticClientError.needsSignIn(error)
        }
    }

    var isSearching = false

    func search(_ text: String, _ client: AtticClient?) async {
        let text = text.trimmingCharacters(in: .whitespaces)
        guard let client, text.count >= 2 else {
            self.results = nil
            return
        }
        self.isSearching = true
        defer { self.isSearching = false }
        do {
            self.results = try await client.search(text)
        } catch is CancellationError {
        } catch {
            self.error = error.localizedDescription
            self.needsSignIn = AtticClientError.needsSignIn(error)
        }
    }

    func upload(_ urls: [URL], _ client: AtticClient?) async {
        guard let client else { return }
        for url in urls {
            let name = url.lastPathComponent
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            let progress = Progress()
            self.uploads[name] = 0
            let watcher = Task { @MainActor in
                while !Task.isCancelled {
                    self.uploads[name] = progress.fractionCompleted
                    try? await Task.sleep(for: .milliseconds(250))
                }
            }
            do {
                _ = try await client.upload(url, parentID: self.folderID, name: name, progress: progress)
                ActivityLog.record(.uploaded, name: name)
            } catch {
                self.error = error.localizedDescription
            }
            watcher.cancel()
            self.uploads[name] = nil
        }
        await self.load(client)
    }
}

struct FolderView: View {
    @Environment(AppModel.self) private var model
    let folderID: UUID
    let title: String
    var showsRecents = false
    /// The Search tab: results for the whole Attic instead of this folder's contents.
    var isSearch = false

    @State private var folder: FolderModel
    @State private var query = ""
    @State private var preview: URL?
    @State private var sharing: ItemDTO?
    @State private var renaming: ItemDTO?
    @State private var newName = ""
    @State private var creatingFolder = false
    @State private var importing = false
    @State private var downloading: UUID?

    init(folderID: UUID, title: String, showsRecents: Bool = false, isSearch: Bool = false) {
        self.folderID = folderID
        self.title = title
        self.showsRecents = showsRecents
        self.isSearch = isSearch
        self._folder = State(initialValue: FolderModel(folderID: folderID))
    }

    var body: some View {
        self.sheets(Group {
            if self.isSearch {
                self.searchList
            } else {
                self.folderList
            }
        })
    }

    private var searchList: some View {
        List {
            if let results = self.folder.results {
                ForEach(results) { self.row($0) }
            }
        }
        .overlay {
            if self.folder.results == nil {
                if self.folder.isSearching {
                    ProgressView()
                } else {
                    ContentUnavailableView("Search Your Attic", systemImage: "magnifyingglass",
                                           description: Text("Find files and folders by name, anywhere in your Attic."))
                }
            } else if self.folder.results?.isEmpty == true, !self.folder.isSearching {
                ContentUnavailableView.search(text: self.query)
            }
        }
        .navigationTitle(self.title)
        .searchable(text: self.$query, prompt: "Files and folders")
        .task(id: self.query) {
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            await self.folder.search(self.query, self.model.client)
        }
    }

    private var folderList: some View {
        List {
            if self.showsRecents { RecentsSection(open: self.open) }
            if !self.folder.uploads.isEmpty {
                Section("Uploading") {
                    ForEach(self.folder.uploads.sorted { $0.key < $1.key }, id: \.key) { name, fraction in
                        VStack(alignment: .leading) {
                            Text(name)
                            ProgressView(value: fraction)
                            Text("Uploading · \(Int(fraction * 100))%").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            Section(self.showsRecents ? String(localized: "My Attic") : "") {
                ForEach(self.folder.items) { self.row($0) }
            }
        }
        .overlay {
            if self.folder.items.isEmpty, !self.folder.isLoading, self.folder.uploads.isEmpty {
                ContentUnavailableView("Empty Folder", systemImage: "folder", description: Text("Add files with the + button."))
            }
        }
        .navigationTitle(self.title)
        .refreshable { await self.folder.load(self.model.client) }
        .task { await self.folder.load(self.model.client) }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button("Upload Files…", systemImage: "square.and.arrow.up") { self.importing = true }
                    Button("New Folder", systemImage: "folder.badge.plus") {
                        self.newName = ""
                        self.creatingFolder = true
                    }
                } label: {
                    Image(systemName: "plus")
                }
            }
        }
        .fileImporter(isPresented: self.$importing, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            if case let .success(urls) = result { Task { await self.folder.upload(urls, self.model.client) } }
        }
        .alert("New Folder", isPresented: self.$creatingFolder) {
            TextField("Name", text: self.$newName)
            Button("Cancel", role: .cancel) {}
            Button("Create") {
                Task {
                    _ = try? await self.model.client?.createFolder(named: self.newName, in: self.folderID)
                    await self.folder.load(self.model.client)
                }
            }
        }
    }

    /// Quick Look, Share, Rename and errors: the same for a folder and for search results.
    private func sheets(_ content: some View) -> some View {
        content
            .quickLookPreview(self.$preview)
        .sheet(item: self.$sharing) { item in
            ShareLinkSheet(item: item)
        }
        .alert("Rename", isPresented: Binding(get: { self.renaming != nil }, set: { if !$0 { self.renaming = nil } })) {
            TextField("Name", text: self.$newName)
            Button("Cancel", role: .cancel) {}
            Button("Rename") {
                guard let item = self.renaming else { return }
                Task {
                    _ = try? await self.model.client?.update(item.id, UpdateItemRequest(name: self.newName, baseMetadataVersion: item.metadataVersion))
                    await self.refresh()
                }
            }
        }
        .alert(self.folder.needsSignIn ? "Sign In Again" : "Something went wrong",
               isPresented: Binding(get: { self.folder.error != nil }, set: { if !$0 { self.folder.error = nil } })) {
            if self.folder.needsSignIn {
                Button("Sign In Again") { Task { await self.model.signInAgain() } }
                Button("Not Now", role: .cancel) {}
            } else {
                Button("OK", role: .cancel) {}
            }
        } message: {
            Text(self.folder.error ?? "")
        }
    }

    @ViewBuilder
    private func row(_ item: ItemDTO) -> some View {
        Group {
            if item.kind == .folder {
                NavigationLink {
                    FolderView(folderID: item.id, title: item.name)
                } label: {
                    ItemRow(item: item, isDownloading: false)
                }
            } else {
                Button { self.open(item) } label: {
                    ItemRow(item: item, isDownloading: self.downloading == item.id)
                }
                .buttonStyle(.plain)
            }
        }
        .contextMenu { self.menu(item) }
        .swipeActions {
            if item.capabilities.canDelete {
                Button("Delete", systemImage: "trash", role: .destructive) { self.delete(item) }
            }
            if item.capabilities.canShare {
                Button("Share", systemImage: "link") { self.sharing = item }.tint(.accentColor)
            }
        }
    }

    @ViewBuilder
    private func menu(_ item: ItemDTO) -> some View {
        if item.capabilities.canShare {
            Button("Copy Link", systemImage: "link") {
                Task {
                    if let link = try? await self.model.client?.copyLink(for: item.id) {
                        UIPasteboard.general.url = link.url
                        ActivityLog.record(.linkCopied, name: item.name)
                    }
                }
            }
            Button("Share…", systemImage: "person.badge.plus") { self.sharing = item }
        }
        if item.capabilities.canRename {
            Button("Rename", systemImage: "pencil") {
                self.newName = item.name
                self.renaming = item
            }
        }
        if item.capabilities.canDelete {
            Button("Delete", systemImage: "trash", role: .destructive) { self.delete(item) }
        }
    }

    private func open(_ item: ItemDTO) {
        guard item.kind == .file, self.downloading == nil, let client = self.model.client else { return }
        self.downloading = item.id
        Task {
            defer { self.downloading = nil }
            do {
                let (temp, _) = try await client.download(item.id)
                // Quick Look needs the real name to pick a viewer.
                let folder = FileManager.default.temporaryDirectory.appending(path: item.id.uuidString, directoryHint: .isDirectory)
                try? FileManager.default.removeItem(at: folder)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let named = folder.appending(path: item.name)
                try FileManager.default.moveItem(at: temp, to: named)
                ActivityLog.record(.downloaded, name: item.name)
                self.preview = named
            } catch {
                self.folder.error = error.localizedDescription
            }
        }
    }

    private func delete(_ item: ItemDTO) {
        Task {
            do {
                try await self.model.client?.delete(item.id, baseContentVersion: item.kind == .file ? item.contentVersion : nil)
            } catch {
                self.folder.error = error.localizedDescription
            }
            await self.refresh()
        }
    }

    /// Reloads what's on screen: the folder, or the search results.
    private func refresh() async {
        if self.isSearch {
            await self.folder.search(self.query, self.model.client)
        } else {
            await self.folder.load(self.model.client)
        }
    }
}

struct ItemRow: View {
    let item: ItemDTO
    let isDownloading: Bool

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: self.symbol)
                .font(.title2)
                .foregroundStyle(self.item.kind == .folder ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                .frame(width: 34)
            VStack(alignment: .leading, spacing: 2) {
                Text(self.item.name).lineLimit(1)
                Text(self.detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if self.isDownloading { ProgressView() }
        }
        .contentShape(.rect)
    }

    private var symbol: String {
        if self.item.kind == .folder { return self.item.isShared ? "folder.badge.person.crop" : "folder.fill" }
        let ext = (self.item.name as NSString).pathExtension.lowercased()
        guard let type = UTType(filenameExtension: ext) else { return "doc" }
        if type.conforms(to: .image) { return "photo" }
        if type.conforms(to: .movie) { return "film" }
        if type.conforms(to: .audio) { return "waveform" }
        if type.conforms(to: .pdf) { return "doc.richtext" }
        if type.conforms(to: .archive) { return "doc.zipper" }
        if type.conforms(to: .sourceCode) { return "chevron.left.forwardslash.chevron.right" }
        if type.conforms(to: .text) { return "doc.text" }
        return "doc"
    }

    private var detail: String {
        var parts: [String] = []
        if self.item.kind == .file { parts.append(self.item.size.formattedFileSize) }
        parts.append(self.item.modifiedAt.formatted(.relative(presentation: .named)))
        if self.item.isShared { parts.append(String(localized: "shared")) }
        if self.item.hasActiveLink { parts.append(String(localized: "link active")) }
        return parts.joined(separator: " · ")
    }
}

/// The last few files opened or added on this iPhone.
struct RecentsSection: View {
    let open: (ItemDTO) -> Void
    @State private var entries: [ActivityLog.Entry] = []

    var body: some View {
        if !self.entries.isEmpty {
            Section("Recents") {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        ForEach(self.entries.prefix(8)) { entry in
                            VStack(spacing: 6) {
                                Image(systemName: "doc")
                                    .font(.title)
                                    .frame(width: 64, height: 64)
                                    .background(.background.secondary, in: .rect(cornerRadius: 12))
                                Text(entry.name).font(.caption).lineLimit(1).frame(width: 76)
                            }
                        }
                    }
                }
            }
            .task { self.entries = ActivityLog.entries().filter { $0.kind != .linkCopied } }
        } else {
            Color.clear.frame(height: 0).listRowBackground(Color.clear)
                .task { self.entries = ActivityLog.entries().filter { $0.kind != .linkCopied } }
        }
    }
}
