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
    /// What the list shows: a folder's contents, or one of the server's lists.
    enum Source {
        case folder, starred, recent
    }

    let folderID: UUID
    let source: Source
    var items: [ItemDTO] = []
    var results: [ItemDTO]?
    var isLoading = false
    var error: String?
    /// Whether the error is one only signing in again fixes.
    var needsSignIn = false
    var uploads: [String: Double] = [:]

    init(folderID: UUID, source: Source = .folder) {
        self.folderID = folderID
        self.source = source
    }

    func load(_ client: AtticClient?) async {
        guard let client else { return }
        self.isLoading = true
        defer { self.isLoading = false }
        do {
            switch self.source {
            case .starred:
                self.items = try await client.starred()
                self.error = nil
                return
            case .recent:
                self.items = try await client.recent()
                self.error = nil
                return
            case .folder:
                break
            }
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
    /// The item whose name is being edited in place, as Files does for Rename and New Folder.
    @State private var renaming: ItemDTO?
    /// A folder just made by New Folder: its first name counts as creating it, not a rename.
    @State private var newFolder: UUID?
    @State private var newName = ""
    /// The whole name is selected when editing starts, so typing replaces it.
    @State private var nameSelection: TextSelection?
    @FocusState private var nameFocused: Bool
    @State private var importing = false
    @State private var downloading: UUID?
    @State private var recents: [ActivityLog.Entry] = []
    @State private var showingDeleted = false
    @State private var rewinding = false
    @State private var requestingFiles = false
    @State private var commenting: ItemDTO?

    init(folderID: UUID, title: String, showsRecents: Bool = false, isSearch: Bool = false, source: FolderModel.Source = .folder) {
        self.folderID = folderID
        self.title = title
        self.showsRecents = showsRecents
        self.isSearch = isSearch
        self._folder = State(initialValue: FolderModel(folderID: folderID, source: source))
    }

    private var isFolder: Bool { self.folder.source == .folder }

    private func supports(_ feature: ServerFeature) -> Bool {
        self.model.account?.supports(feature) == true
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
                                           description: self.model.account?.supports(.contentSearch) == true
                                               ? Text("Find files and folders by name, and files by the words inside them, anywhere in your Attic.")
                                               : Text("Find files and folders by name, anywhere in your Attic."))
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
            if self.showsRecents, self.supports(.stars) {
                Section {
                    NavigationLink {
                        FolderView(folderID: self.folderID, title: String(localized: "Starred"), source: .starred)
                    } label: {
                        Label("Starred", systemImage: "star")
                    }
                    NavigationLink {
                        FolderView(folderID: self.folderID, title: String(localized: "Recent"), source: .recent)
                    } label: {
                        Label("Recent", systemImage: "clock")
                    }
                }
            }
            // The server's Recent replaces this iPhone's own list where it's offered.
            if self.showsRecents, !self.supports(.stars), !self.recents.isEmpty { RecentsSection(entries: self.recents) }
            if !self.folder.uploads.isEmpty {
                Section("Uploading") {
                    ForEach(self.folder.uploads.sorted { $0.key < $1.key }, id: \.key) { name, fraction in
                        VStack(alignment: .leading) {
                            Text(name)
                            ProgressView(value: fraction)
                            Text("Uploading · \(fraction, format: .percent.precision(.fractionLength(0)))").font(.caption).foregroundStyle(.secondary)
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
                switch self.folder.source {
                case .folder:
                    ContentUnavailableView("Empty Folder", systemImage: "folder", description: Text("Add files with the + button."))
                case .starred:
                    ContentUnavailableView("Nothing Starred", systemImage: "star",
                                           description: Text("Touch and hold a file or folder and choose Star to keep it here, on all your devices."))
                case .recent:
                    ContentUnavailableView("Nothing Recent", systemImage: "clock",
                                           description: Text("Files you and others change show up here."))
                }
            }
        }
        .navigationTitle(self.title)
        .refreshable { await self.folder.load(self.model.client) }
        .task {
            if self.showsRecents { self.recents = ActivityLog.entries().filter(\.kind.isFile) }
            await self.folder.load(self.model.client)
        }
        .toolbar { if self.isFolder { self.folderToolbar } }
        .sheet(isPresented: self.$showingDeleted) {
            DeletedItemsView(folderID: self.folderID, folderName: self.title) {
                Task { await self.folder.load(self.model.client) }
            }
        }
        .sheet(isPresented: self.$rewinding) {
            RewindView(folderID: self.folderID, folderName: self.title) {
                Task { await self.folder.load(self.model.client) }
            }
        }
        .sheet(isPresented: self.$requestingFiles) {
            RequestFilesView(folderID: self.folderID, folderName: self.title)
        }
        .fileImporter(isPresented: self.$importing, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            if case let .success(urls) = result { Task { await self.folder.upload(urls, self.model.client) } }
        }
    }

    @ToolbarContentBuilder
    private var folderToolbar: some ToolbarContent {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button("Upload Files…", systemImage: "square.and.arrow.up") { self.importing = true }
                    Button("New Folder", systemImage: "folder.badge.plus") {
                        Task { await self.createFolder() }
                    }
                } label: {
                    Label("Add", systemImage: "plus")
                }
            }
            // Secondary actions go in the toolbar's own ⋯ menu.
            if self.model.account?.supports(.deletedItems) == true {
                ToolbarItem(placement: .secondaryAction) {
                    Button("Deleted Items", systemImage: "trash") { self.showingDeleted = true }
                }
            }
            if self.model.account?.supports(.rewind) == true {
                ToolbarItem(placement: .secondaryAction) {
                    Button("Rewind Folder…", systemImage: "clock.arrow.circlepath") { self.rewinding = true }
                }
            }
            // Not for the top folder, which can't have links.
            if self.supports(.fileRequests), !self.showsRecents {
                ToolbarItem(placement: .secondaryAction) {
                    Button("Request Files…", systemImage: "tray.and.arrow.down") { self.requestingFiles = true }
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
        .sheet(item: self.$commenting) { item in
            CommentsView(item: item)
        }
        // Leaving the name field (tapping elsewhere, scrolling the keyboard away) keeps the name.
        .onChange(of: self.nameFocused) { _, focused in
            if !focused, self.renaming != nil { Task { await self.commitRename() } }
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
        if self.renaming?.id == item.id {
            ItemRow(item: item, isDownloading: false, editingName: self.$newName, selection: self.$nameSelection, focus: self.$nameFocused) {
                Task { await self.commitRename() }
            }
        } else {
            self.plainRow(item)
        }
    }

    @ViewBuilder
    private func plainRow(_ item: ItemDTO) -> some View {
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
        if self.supports(.stars) {
            let starred = item.isStarred == true
            Button(starred ? "Unstar" : "Star", systemImage: starred ? "star.slash" : "star") {
                Task { await self.setStarred(item, !starred) }
            }
        }
        if self.supports(.comments) {
            Button("Comments", systemImage: "bubble.left") { self.commenting = item }
        }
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
            Button("Rename", systemImage: "pencil") { self.startRenaming(item) }
        }
        if item.capabilities.canDelete {
            Button("Delete", systemImage: "trash", role: .destructive) { self.delete(item) }
        }
    }

    private func startRenaming(_ item: ItemDTO) {
        self.newName = item.name
        // Files selects the name up to the extension, so typing keeps ".pdf".
        let ext = (item.name as NSString).pathExtension
        let end = item.kind == .file && !ext.isEmpty
            ? item.name.index(item.name.endIndex, offsetBy: -(ext.count + 1))
            : item.name.endIndex
        self.nameSelection = TextSelection(range: item.name.startIndex ..< end)
        self.renaming = item
        // After the context menu has closed, or the field can't take focus.
        Task {
            try? await Task.sleep(for: .milliseconds(350))
            self.nameFocused = true
        }
    }

    /// Saves the edited name. An empty or unchanged name keeps the old one.
    private func commitRename() async {
        guard let item = self.renaming else { return }
        self.renaming = nil
        self.nameFocused = false
        let name = self.newName.trimmingCharacters(in: .whitespacesAndNewlines)
        let isNew = item.id == self.newFolder
        self.newFolder = nil
        guard !name.isEmpty, name != item.name else {
            if isNew { ActivityLog.record(.created, name: item.name) }
            return
        }
        do {
            if let renamed = try await self.model.client?.update(item.id, UpdateItemRequest(name: name, baseMetadataVersion: item.metadataVersion)) {
                ActivityLog.record(isNew ? .created : .renamed, name: renamed.name)
            }
        } catch {
            self.folder.error = error.localizedDescription
        }
        await self.refresh()
    }

    /// Like Files: an "untitled folder" appears at once with its name ready to type over.
    private func createFolder() async {
        guard let client = self.model.client else { return }
        let taken = Set(self.folder.items.map { $0.name.lowercased() })
        let base = String(localized: "untitled folder")
        var name = base
        var number = 2
        while taken.contains(name.lowercased()) {
            name = "\(base) \(number)"
            number += 1
        }
        do {
            let created = try await client.createFolder(named: name, in: self.folderID)
            withAnimation(.snappy) {
                self.folder.items.insert(created, at: self.folder.items.firstIndex { $0.kind != .folder || $0.name.lowercased() > name.lowercased() } ?? self.folder.items.endIndex)
            }
            self.newFolder = created.id
            self.startRenaming(created)
        } catch {
            self.folder.error = error.localizedDescription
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

    private func setStarred(_ item: ItemDTO, _ starred: Bool) async {
        do {
            guard let updated = try await self.model.client?.setStarred(item.id, starred) else { return }
            withAnimation(.snappy) {
                if self.folder.source == .starred, !starred {
                    self.folder.items.removeAll { $0.id == item.id }
                } else if let index = self.folder.items.firstIndex(where: { $0.id == item.id }) {
                    self.folder.items[index].isStarred = updated.isStarred
                }
                if let index = self.folder.results?.firstIndex(where: { $0.id == item.id }) {
                    self.folder.results?[index].isStarred = updated.isStarred
                }
            }
        } catch {
            self.folder.error = error.localizedDescription
        }
    }

    private func delete(_ item: ItemDTO) {
        Task {
            do {
                if let client = self.model.client {
                    try await client.delete(item.id, baseContentVersion: item.kind == .file ? item.contentVersion : nil)
                    ActivityLog.record(.deleted, name: item.name)
                }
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
    /// Set while the name is edited in place.
    var editingName: Binding<String>?
    var selection: Binding<TextSelection?>?
    var focus: FocusState<Bool>.Binding?
    var onCommit: () -> Void = {}

    var body: some View {
        HStack(spacing: 12) {
            ItemThumbnail(item: self.item)
            VStack(alignment: .leading, spacing: 2) {
                if let editingName, let focus {
                    TextField("Name", text: editingName, selection: self.selection ?? .constant(nil))
                        .focused(focus)
                        .submitLabel(.done)
                        .autocorrectionDisabled()
                        .onSubmit(self.onCommit)
                } else {
                    HStack(spacing: 4) {
                        Text(self.item.name).lineLimit(1).truncationMode(.middle)
                        if self.item.isStarred == true {
                            Image(systemName: "star.fill")
                                .font(.caption2)
                                .foregroundStyle(.yellow)
                                .accessibilityLabel(Text("Starred"))
                        }
                    }
                }
                Text(self.detail).font(.caption).foregroundStyle(.secondary)
                if let snippet = self.item.snippet {
                    Text(verbatim: "…\(snippet)…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }
            Spacer()
            if self.isDownloading { ProgressView() }
        }
        .contentShape(.rect)
    }

    /// The SF Symbol for a file, from its name's extension.
    static func symbol(forFileNamed name: String) -> String {
        let ext = (name as NSString).pathExtension.lowercased()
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
    let entries: [ActivityLog.Entry]

    var body: some View {
        Section("Recents") {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 12) {
                    ForEach(self.entries.prefix(8)) { entry in
                        VStack(spacing: 6) {
                            Image(systemName: ItemRow.symbol(forFileNamed: entry.name))
                                .font(.title)
                                .foregroundStyle(.secondary)
                                .frame(width: 64, height: 64)
                                .background(.background.secondary, in: .rect(cornerRadius: 12))
                            Text(entry.name)
                                .font(.caption)
                                .lineLimit(2)
                                .multilineTextAlignment(.center)
                                .truncationMode(.middle)
                                .frame(width: 76)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
                .padding(.vertical, 4)
            }
            .scrollClipDisabled()
        }
    }
}


#if DEBUG
    import AtticSampleData

    #Preview("Files") {
        FilesTab()
            .environment(PreviewData.model)
    }

    #Preview("Folder") {
        NavigationStack {
            FolderView(folderID: PreviewData.folder.id, title: PreviewData.folder.name)
        }
        .environment(PreviewData.model)
    }

    #Preview("Rows") {
        List {
            ForEach(SampleData.rootChildren) { item in
                ItemRow(item: item, isDownloading: false)
            }
            ItemRow(item: PreviewData.file, isDownloading: true)
        }
    }

    #Preview("Recents") {
        List { RecentsSection(entries: PreviewData.recents) }
    }
#endif
