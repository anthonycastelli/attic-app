import AtticAPI
import AtticKit
import AtticUI
import SwiftUI

/// The Shared tab: folders shared with or by this person, and their active links.
struct SharedTab: View {
    @Environment(AppModel.self) private var model
    @State private var folders: [ItemDTO] = []
    @State private var links: [ShareLinkDTO] = []

    var body: some View {
        NavigationStack {
            List {
                Section("Shared folders") {
                    if self.folders.isEmpty { Text("No shared folders yet.").foregroundStyle(.secondary) }
                    ForEach(self.folders) { folder in
                        NavigationLink {
                            FolderView(folderID: folder.id, title: folder.name)
                        } label: {
                            ItemRow(item: folder, isDownloading: false)
                        }
                    }
                }
                Section("Your links") {
                    if self.links.isEmpty { Text("No active links.").foregroundStyle(.secondary) }
                    ForEach(self.links) { link in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(link.itemName)
                            Text(Self.summary(link)).font(.caption).foregroundStyle(.secondary)
                        }
                        .swipeActions {
                            Button("Turn Off", role: .destructive) {
                                Task {
                                    try? await self.model.client?.revokeLink(link.id)
                                    await self.load()
                                }
                            }
                            Button("Copy") { UIPasteboard.general.url = link.url }.tint(.accentColor)
                        }
                    }
                }
            }
            .navigationTitle("Shared")
            .refreshable { await self.load() }
            .task { await self.load() }
        }
    }

    static func summary(_ link: ShareLinkDTO) -> String {
        var parts = [link.kind == .private ? String(localized: "Password") : String(localized: "Anyone with the link")]
        if let expires = link.expiresAt { parts.append(String(localized: "expires \(expires.formatted(date: .abbreviated, time: .omitted))")) }
        parts.append(String(localized: "opened \(link.downloadCount) times"))
        return parts.joined(separator: " · ")
    }

    private func load() async {
        guard let client = self.model.client, let root = self.model.account?.rootItemID else { return }
        self.folders = ((try? await client.children(of: root).items) ?? []).filter { $0.isShared && $0.kind == .folder }
        self.links = (try? await client.myLinks()) ?? []
    }
}

/// The Activity tab: what this iPhone uploaded, downloaded and shared.
struct ActivityTab: View {
    @State private var entries: [ActivityLog.Entry] = []

    var body: some View {
        NavigationStack {
            List(self.entries) { entry in
                HStack {
                    Image(systemName: Self.symbol(entry.kind)).foregroundStyle(.secondary).frame(width: 28)
                    VStack(alignment: .leading) {
                        Text(entry.name)
                        Text("\(Self.verb(entry.kind)) · \(entry.at.formatted(.relative(presentation: .named)))")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .overlay {
                if self.entries.isEmpty {
                    ContentUnavailableView("No Activity Yet", systemImage: "clock", description: Text("Files you open, add and share show up here."))
                }
            }
            .navigationTitle("Activity")
            .task { self.entries = ActivityLog.entries() }
            .refreshable { self.entries = ActivityLog.entries() }
        }
    }

    static func symbol(_ kind: ActivityLog.Kind) -> String {
        switch kind {
        case .uploaded: "arrow.up.circle"
        case .downloaded: "arrow.down.circle"
        case .conflict: "exclamationmark.triangle"
        case .linkCopied: "link"
        }
    }

    static func verb(_ kind: ActivityLog.Kind) -> String {
        switch kind {
        case .uploaded: String(localized: "Uploaded")
        case .downloaded: String(localized: "Downloaded")
        case .conflict: String(localized: "Kept both versions")
        case .linkCopied: String(localized: "Link copied")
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
                    Section(account.serverName) {
                        LabeledContent("Signed in as", value: account.user.displayName)
                        QuotaBar(user: account.user)
                    }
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
                    if account.user.role.isAdmin {
                        Section {
                            NavigationLink("Admin") {
                                Form { AdminSettings() }.navigationTitle("Admin")
                            }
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
