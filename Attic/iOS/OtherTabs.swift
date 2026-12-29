import AtticAPI
import AtticKit
import AtticUI
import SwiftUI

/// The Shared tab: folders shared with or by this person, and their active links.
struct SharedTab: View {
    @Environment(AppModel.self) private var model
    @State private var folders: [ItemDTO] = []
    @State private var links: [ShareLinkDTO] = []
    @State private var hasLoaded = false
    @State private var error: String?
    @State private var copiedLink: UUID?

    var body: some View {
        NavigationStack {
            List {
                if !self.folders.isEmpty {
                    Section("Shared Folders") {
                        ForEach(self.folders) { folder in
                            NavigationLink {
                                FolderView(folderID: folder.id, title: folder.name)
                            } label: {
                                ItemRow(item: folder, isDownloading: false)
                            }
                        }
                    }
                }
                if !self.links.isEmpty {
                    Section {
                        ForEach(self.links) { link in
                            // Tapping a link offers what you'd do with it, like a Mail address.
                            Menu {
                                self.actions(for: link)
                            } label: {
                                LinkRow(link: link, isCopied: self.copiedLink == link.id)
                            }
                            .buttonStyle(.plain)
                            .contextMenu { self.actions(for: link) }
                            .swipeActions {
                                Button("Turn Off", systemImage: "link.badge.minus", role: .destructive) {
                                    Task { await self.turnOff(link) }
                                }
                                Button("Copy", systemImage: "document.on.document") { self.copy(link) }
                                    .tint(.accentColor)
                            }
                        }
                    } header: {
                        Text("Your Links")
                    } footer: {
                        Text("Anyone with a link can open it until it expires or you turn it off.")
                    }
                }
            }
            .overlay {
                if self.hasLoaded, self.folders.isEmpty, self.links.isEmpty {
                    ContentUnavailableView("Nothing Shared Yet", systemImage: "person.2",
                                           description: Text("Folders you share with family, and links you send, show up here."))
                }
            }
            .navigationTitle("Shared")
            .refreshable { await self.load() }
            .task { await self.load() }
            .alert("Couldn't Turn Off the Link", isPresented: Binding(get: { self.error != nil }, set: { if !$0 { self.error = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(self.error ?? "")
            }
        }
    }

    @ViewBuilder
    private func actions(for link: ShareLinkDTO) -> some View {
        Button("Copy Link", systemImage: "document.on.document") { self.copy(link) }
        ShareLink(item: link.url) { Label("Share…", systemImage: "square.and.arrow.up") }
        Divider()
        Button("Turn Off Link", systemImage: "link.badge.minus", role: .destructive) {
            Task { await self.turnOff(link) }
        }
    }

    private func copy(_ link: ShareLinkDTO) {
        UIPasteboard.general.url = link.url
        withAnimation(.snappy) { self.copiedLink = link.id }
        Task {
            try? await Task.sleep(for: .seconds(2))
            if self.copiedLink == link.id { withAnimation(.snappy) { self.copiedLink = nil } }
        }
    }

    private func turnOff(_ link: ShareLinkDTO) async {
        do {
            try await self.model.client?.revokeLink(link.id)
            withAnimation { self.links.removeAll { $0.id == link.id } }
        } catch {
            self.error = error.localizedDescription
        }
    }

    static func summary(_ link: ShareLinkDTO) -> String {
        var parts: [String]
        if link.isFileRequest == true {
            parts = [String(localized: "File request"),
                     String(AttributedString(localized: "^[\(link.uploadCount ?? 0) file](inflect: true) received").characters)]
        } else {
            parts = [link.kind == .private ? String(localized: "Password") : String(localized: "Anyone with the link")]
        }
        if let expires = link.expiresAt { parts.append(String(localized: "expires \(expires.formatted(date: .abbreviated, time: .omitted))")) }
        // Newer servers count page views; older ones only downloads.
        let opened = link.viewCount ?? link.downloadCount
        if opened == 0 {
            parts.append(String(localized: "not opened yet"))
        } else if let last = link.lastViewedAt {
            parts.append(String(AttributedString(localized: "opened ^[\(opened) time](inflect: true), last \(last.formatted(.relative(presentation: .named)))").characters))
        } else {
            parts.append(String(AttributedString(localized: "opened ^[\(opened) time](inflect: true)").characters))
        }
        if let max = link.maxDownloads { parts.append(String(localized: "\(link.downloadCount) of \(max) downloads")) }
        return parts.joined(separator: " · ")
    }

    private func load() async {
        guard let client = self.model.client, let root = self.model.account?.rootItemID else { return }
        self.folders = ((try? await client.children(of: root).items) ?? []).filter { $0.isShared && $0.kind == .folder }
        self.links = (try? await client.myLinks()) ?? []
        self.hasLoaded = true
    }
}

/// One link in Shared › Your Links: what it opens, who can open it, and a check once copied.
struct LinkRow: View {
    let link: ShareLinkDTO
    let isCopied: Bool

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: self.link.isFileRequest == true ? "tray.and.arrow.down" : self.link.kind == .private ? "lock.fill" : "link")
                .font(.title3)
                .foregroundStyle(.tint)
                .frame(width: 34)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(self.link.itemName).foregroundStyle(.primary).lineLimit(1)
                Text(SharedTab.summary(self.link)).font(.caption).foregroundStyle(.secondary)
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            if self.isCopied {
                Label("Copied", systemImage: "checkmark")
                    .labelStyle(.iconOnly)
                    .foregroundStyle(.tint)
                    .transition(.scale.combined(with: .opacity))
            }
        }
        .contentShape(.rect)
    }
}

/// The Activity tab: what others did in your Attic, from the server, then files syncing
/// now and what this iPhone uploaded, downloaded, shared, renamed and deleted.
struct ActivityTab: View {
    @Environment(AppModel.self) private var model
    @Environment(ServerActivity.self) private var server
    @State private var entries: [ActivityLog.Entry] = []

    var body: some View {
        NavigationStack {
            List {
                if !self.server.notifications.isEmpty {
                    Section("For You") {
                        ForEach(self.server.notifications) { note in
                            HStack(alignment: .top) {
                                Image(systemName: ServerActivity.symbol(note.kind))
                                    .foregroundStyle(note.readAt == nil ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                                    .frame(width: 28)
                                VStack(alignment: .leading) {
                                    Text(verbatim: note.text).fontWeight(note.readAt == nil ? .semibold : .regular)
                                    if let path = note.itemPath {
                                        Text(verbatim: path)
                                            .font(.caption).foregroundStyle(.secondary)
                                            .lineLimit(1).truncationMode(.head)
                                    }
                                    Text(note.createdAt.formatted(.relative(presentation: .named)))
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                }
                if !self.entries.isEmpty || !self.model.sync.transfers.isEmpty {
                    Section(self.server.notifications.isEmpty ? "" : String(localized: "On This iPhone")) {
                        // Files the Files app is moving right now, while this tab is open,
                        // each with its own bar until it lands in the list below.
                        ForEach(self.model.sync.transfers) { summary in
                            ForEach(summary.files) { file in
                                TransferringFileRow(file: file, iconWidth: 28, spacing: 8)
                            }
                            MoreTransfersRow(summary: summary, iconWidth: 28, spacing: 8)
                        }
                        ForEach(self.entries) { entry in
                            HStack {
                                Image(systemName: Self.symbol(entry.kind)).foregroundStyle(.secondary).frame(width: 28)
                                VStack(alignment: .leading) {
                                    Text(entry.name)
                                    Text("\(Self.verb(entry.kind)) · \(entry.at.formatted(.relative(presentation: .named)))")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
            }
            .overlay {
                if self.entries.isEmpty, self.server.notifications.isEmpty, self.model.sync.transfers.isEmpty {
                    ContentUnavailableView("No Activity Yet", systemImage: "clock",
                                           description: Text("Files you open, add and share show up here, and so do files others add to folders you share."))
                }
            }
            .navigationTitle("Activity")
            .task { await self.reload() }
            .refreshable { await self.reload() }
            .onAppear { self.model.sync.startUpdating() }
            .onDisappear { self.model.sync.stopUpdating() }
            // Seen once the tab has been open a moment.
            .task {
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled else { return }
                await self.server.markAllRead(self.model.client)
            }
        }
    }

    private func reload() async {
        self.entries = ActivityLog.entries()
        if self.model.account?.supports(.notifications) == true { await self.server.load(self.model.client) }
    }

    static func symbol(_ kind: ActivityLog.Kind) -> String {
        switch kind {
        case .uploaded: "arrow.up.circle"
        case .downloaded: "arrow.down.circle"
        case .conflict: "exclamationmark.triangle"
        case .linkCopied: "link"
        case .created: "folder.badge.plus"
        case .renamed: "pencil"
        case .moved: "folder"
        case .deleted: "trash"
        }
    }

    static func verb(_ kind: ActivityLog.Kind) -> String {
        switch kind {
        case .uploaded: String(localized: "Uploaded")
        case .downloaded: String(localized: "Downloaded")
        case .conflict: String(localized: "Kept both versions")
        case .linkCopied: String(localized: "Link copied")
        case .created: String(localized: "Created")
        case .renamed: String(localized: "Renamed")
        case .moved: String(localized: "Moved")
        case .deleted: String(localized: "Moved to Trash")
        }
    }
}

/// New versions of Attic, near the top of Account: the app (TestFlight or the release
/// page, since iOS can't install it from GitHub) and, for admins, the server.
struct UpdatesSection: View {
    private var updates = UpdateNotices.shared

    var body: some View {
        if self.updates.appUpdate != nil || self.updates.serverUpdate != nil {
            Section {
                if let app = self.updates.appUpdate {
                    Button {
                        Task { await self.updates.updateApp() }
                    } label: {
                        LabeledContent {
                            Image(systemName: "arrow.up.forward.app")
                        } label: {
                            Label {
                                Text("Attic \(app.version) is available")
                                Text("You have \(UpdateNotices.appVersion).")
                            } icon: {
                                Image(systemName: "arrow.down.app")
                            }
                        }
                    }
                }
                if let server = self.updates.serverUpdate {
                    Button {
                        self.updates.openServerUpdatePage()
                    } label: {
                        LabeledContent {
                            Image(systemName: "arrow.up.forward.app")
                        } label: {
                            Label {
                                Text("Your server can update to \(server.version)")
                                Text("Install it from Server › Update in Attic on the web.")
                            } icon: {
                                Image(systemName: "server.rack")
                            }
                        }
                    }
                }
            } header: {
                Text("Updates")
            }
        }
    }
}

/// The Account tab: storage, connection, Files app, admin and signing out.
struct AccountTab: View {
    @Environment(AppModel.self) private var model
    @State private var inFiles = false
    @State private var confirmingSignOut = false

    var body: some View {
        NavigationStack {
            Form {
                if let account = self.model.account {
                    // Who and where, first, as Apple's Settings opens on the person.
                    Section {
                        HStack(spacing: 14) {
                            Text(Initials.of(account.user.displayName))
                                .font(.title2.weight(.semibold))
                                .foregroundStyle(.tint)
                                .frame(width: 56, height: 56)
                                .background(.tint.opacity(0.15), in: .circle)
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(account.user.displayName).font(.title3.weight(.semibold))
                                Text("\(account.user.username) · \(account.serverName)")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(.vertical, 4)
                        .accessibilityElement(children: .combine)
                        QuotaBar(user: account.user)
                        if account.supports(.storageReport) {
                            NavigationLink("Manage Storage") { StorageView() }
                        }
                    }
                    UpdatesSection()
                    if self.model.differentServerHost == nil {
                        SignInMethodsSection()
                    }
                    if let host = self.model.differentServerHost {
                        Section {
                            Button("Sign In Again") { Task { await self.model.signInAgain() } }
                        } footer: {
                            Text("A different Attic server is answering at \(host). If your server was reset or reinstalled, sign in again.")
                        }
                    }
                    Section {
                        LabeledContent("Now", value: self.model.differentServerHost == nil ? self.model.route.label : String(localized: "Different server"))
                        LabeledContent("At home", value: account.lanURL?.host() ?? "—")
                        LabeledContent("Away from home", value: account.remoteURL?.host() ?? "Not set up")
                    } header: {
                        Text("Connection")
                    } footer: {
                        Text("Attic switches automatically. Files sync directly at home.")
                    }
                    Section {
                        Toggle("Show in Files", isOn: Binding(get: { self.inFiles }, set: { value in
                            self.inFiles = value
                            Task {
                                if value { try? await self.model.domains.add() } else { await self.model.domains.removeAll() }
                            }
                        }))
                    } footer: {
                        Text("Browse and save to Attic from any app, under Locations in Files.")
                    }
                    CameraUploadsSection()
                    Section {
                        NavigationLink {
                            Form { NotificationsPane() }.navigationTitle("Notifications")
                        } label: {
                            Label("Notifications", systemImage: "bell.badge")
                        }
                    }
                    LinkExpirySection()
                    if account.user.role.isAdmin {
                        Section {
                            NavigationLink {
                                Form { AdminSettings() }.navigationTitle("Admin")
                            } label: {
                                Label("People and Storage", systemImage: "person.2.badge.gearshape")
                            }
                        } header: {
                            Text("Admin")
                        }
                    }
                }
                Section {
                    Button("Sign Out", role: .destructive) { self.confirmingSignOut = true }
                }
            }
            .navigationTitle("Account")
            .task {
                self.inFiles = await self.model.domains.isAdded()
                await self.model.refreshAccount()
            }
            .confirmationDialog("Sign out of Attic?", isPresented: self.$confirmingSignOut, titleVisibility: .visible) {
                Button("Sign Out", role: .destructive) { Task { await self.model.signOut() } }
            } message: {
                Text("Files you haven't opened stay on your server. Attic leaves the Files app on this \(DeviceName.current).")
            }
        }
    }
}

#if DEBUG
    import AtticSampleData

    #Preview("Shared") {
        SharedTab()
            .environment(PreviewData.model)
    }

    #Preview("Links") {
        List {
            LinkRow(link: SampleData.link(), isCopied: false)
            LinkRow(link: SampleData.link(maxDownloads: 5), isCopied: true)
            LinkRow(link: SampleData.link(to: PreviewData.folder, isFileRequest: true), isCopied: false)
        }
    }

    #Preview("Activity") {
        ActivityTab()
            .environment(PreviewData.model)
            .environment(PreviewData.activity)
    }

    #Preview("Account") {
        AccountTab()
            .environment(PreviewData.model)
    }
#endif
