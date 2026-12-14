import AtticAPI
import AtticKit
import SwiftUI

struct ActionProgress: View {
    let title: String

    var body: some View {
        HStack(spacing: 10) {
            ProgressView().controlSize(.small)
            Text(self.title)
        }
    }
}

struct ActionMessage: View {
    let title: LocalizedStringKey
    let message: String
    let onDone: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(self.title).font(.headline)
            Text(self.message).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("OK", action: self.onDone).keyboardShortcut(.defaultAction)
            }
        }
    }
}

/// "Private Link": a password, an expiry and who can open it, from the mockup.
struct PrivateLinkView: View {
    let client: AtticClient
    let itemID: UUID
    let onDone: () -> Void

    @State private var item: ItemDTO?
    /// The admin's longest allowed, so choices past it can't be picked; `nil` until loaded.
    @State private var preferences: LinkPreferencesDTO?
    @State private var password = PrivateLinkView.suggestedPassword()
    @State private var days = 7
    @State private var allowDownload = true
    @State private var requireSignIn = false
    @State private var isWorking = false
    @State private var copiedPassword = false
    @State private var error: String?

    /// Three words of letters and digits: easy to read out, hard to guess.
    static func suggestedPassword() -> String {
        let letters = Array("abcdefghjkmnpqrstuvwxyz23456789")
        return (0..<3).map { _ in String((0..<4).map { _ in letters.randomElement()! }) }.joined(separator: "-")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Private Link").font(.title2.bold())
                if let item { Text(item.name).foregroundStyle(.secondary) }
            }
            Form {
                HStack {
                    TextField("Password", text: self.$password).monospaced()
                    Button("New") { self.password = Self.suggestedPassword() }
                }
                Picker("Expires", selection: self.$days) {
                    ForEach([1, 7, 30, 60, 90, 0], id: \.self) { days in
                        Text(Self.expiryLabel(days))
                            .tag(days)
                            .selectionDisabled(!(self.preferences?.allows(days) ?? true))
                    }
                }
                Toggle("Allow downloads", isOn: self.$allowDownload)
                Toggle("Only people signed in to Attic", isOn: self.$requireSignIn)
            }
            .formStyle(.grouped)
            Text("Attic keeps only a hash of the password, so copy it now and send it separately from the link.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let error { Text(error).foregroundStyle(.red).font(.callout) }
            HStack {
                Button(self.copiedPassword ? "Password Copied" : "Copy Password") {
                    Pasteboard.copy(self.password)
                    self.copiedPassword = true
                }
                Spacer()
                Button("Cancel", role: .cancel, action: self.onDone)
                Button("Copy Link", action: self.create)
                    .keyboardShortcut(.defaultAction)
                    .disabled(self.password.count < 6 || self.isWorking)
            }
        }
        .task {
            self.item = try? await self.client.item(self.itemID)
            self.preferences = try? await self.client.linkPreferences()
        }
    }

    static func expiryLabel(_ days: Int) -> String {
        switch days {
        case 0: String(localized: "Never")
        case 1: String(localized: "Tomorrow")
        default: String(localized: "In \(days) days")
        }
    }

    private func create() {
        self.isWorking = true
        Task {
            defer { self.isWorking = false }
            do {
                let link = try await self.client.createLink(for: self.itemID, CreateShareLinkRequest(
                    kind: .private,
                    password: self.password,
                    expiresInDays: self.days,
                    requireSignIn: self.requireSignIn,
                    allowDownload: self.allowDownload,
                ))
                Pasteboard.copy(link.url.absoluteString)
                ActivityLog.record(.linkCopied, name: link.itemName)
                self.onDone()
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

/// "Share with…": add people on this server to a folder, as editors or viewers.
struct ShareWithView: View {
    let client: AtticClient
    let itemID: UUID
    let onDone: () -> Void

    @State private var info: SharingInfoDTO?
    /// The server's other accounts; `nil` until loaded, or from a server without the list.
    @State private var people: [PersonDTO]?
    @State private var loaded = false
    @State private var username = ""
    @State private var role: SpaceRole = .editor
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Share with…").font(.title2.bold())
            if let members = self.info?.members, !members.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(members, id: \.userID) { member in
                        HStack(spacing: 10) {
                            Text(Self.initials(member.displayName))
                                .font(.caption.bold())
                                .frame(width: 28, height: 28)
                                .background(.tint.opacity(0.18), in: .circle)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(member.displayName)
                                Text("@\(member.username)").font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text(member.isOwner ? "Owner" : member.role == .editor ? "Can edit" : "Can view")
                                .foregroundStyle(.secondary)
                            if !member.isOwner, self.canInvite, let space = self.info?.spaceID {
                                Button("Remove") {
                                    Task {
                                        try? await self.client.removeMember(member.userID, from: space)
                                        await self.load()
                                    }
                                }
                            }
                        }
                        .padding(.vertical, 6)
                        Divider()
                    }
                }
            }
            if !self.loaded {
                ProgressView().frame(maxWidth: .infinity)
            } else if !self.canInvite {
                Text("This folder is inside a shared folder, so it's shared with the same people. Open the shared folder to change who has it.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else if let people {
                if people.isEmpty {
                    Text("No one else has an account on this server yet. An admin can invite people in Admin › People.")
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else if self.available.isEmpty {
                    Text("Everyone on this server already has this folder.").foregroundStyle(.secondary)
                } else {
                    HStack {
                        Picker("Person", selection: self.chosen) {
                            ForEach(self.available) { person in
                                Text("\(person.displayName) (@\(person.username))").tag(person.username)
                            }
                        }
                        .labelsHidden()
                        Picker("Access", selection: self.$role) {
                            Text("Can edit").tag(SpaceRole.editor)
                            Text("Can view").tag(SpaceRole.viewer)
                        }
                        .labelsHidden()
                        .fixedSize()
                    }
                }
            } else {
                // A server from before the list: type the username.
                HStack {
                    TextField("Username", text: self.$username)
                    Picker("Role", selection: self.$role) {
                        Text("Can edit").tag(SpaceRole.editor)
                        Text("Can view").tag(SpaceRole.viewer)
                    }
                    .labelsHidden()
                    .fixedSize()
                }
            }
            Text("People you add see the folder at the top of their Attic. Editors can change files; viewers can only open them.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let error { Text(error).foregroundStyle(.red).font(.callout) }
            HStack {
                Spacer()
                Button("Done", action: self.onDone)
                if self.canInvite {
                    Button("Add") { self.share() }
                        .keyboardShortcut(.defaultAction)
                        .disabled(self.chosen.wrappedValue.isEmpty)
                }
            }
        }
        .task { await self.load() }
    }

    static func initials(_ name: String) -> String {
        name.split(separator: " ").prefix(2).compactMap(\.first).map(String.init).joined().uppercased()
    }

    private var canInvite: Bool { self.info?.canInvite != false }

    /// People who don't have the folder yet.
    private var available: [PersonDTO] {
        let members = Set((self.info?.members ?? []).map(\.userID))
        return (self.people ?? []).filter { !members.contains($0.id) }
    }

    /// The picked person, the first one who can still be added, or what was typed.
    private var chosen: Binding<String> {
        Binding(
            get: {
                guard self.people != nil else { return self.username }
                return self.available.contains { $0.username == self.username } ? self.username : self.available.first?.username ?? ""
            },
            set: { self.username = $0 },
        )
    }

    private func load() async {
        self.info = try? await self.client.sharing(of: self.itemID)
        if self.people == nil { self.people = try? await self.client.people() }
        self.loaded = true
    }

    private func share() {
        let username = self.chosen.wrappedValue
        guard !username.isEmpty else { return }
        Task {
            do {
                self.info = try await self.client.share(self.itemID, with: username, role: self.role)
                self.username = ""
                self.error = nil
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

/// "File Info": where it is, how much space it takes here, versions, links and people.
struct FileInfoView: View {
    let client: AtticClient
    let itemID: UUID
    let onDone: () -> Void

    @State private var item: ItemDTO?
    @State private var info: SharingInfoDTO?
    @State private var versions: [VersionDTO] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("File Info").font(.title2.bold())
            if let item {
                Text(item.name).font(.headline)
                Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 6) {
                    if item.kind == .file {
                        GridRow { Text("File Size").foregroundStyle(.secondary); Text(item.size.formattedFileSize) }
                        GridRow {
                            Text("Versions").foregroundStyle(.secondary)
                            Text(self.versions.isEmpty ? "Only this one" : "\(self.versions.count + 1) versions")
                        }
                    }
                    GridRow { Text("Modified").foregroundStyle(.secondary); Text(item.modifiedAt, format: .dateTime) }
                    GridRow {
                        Text("Links").foregroundStyle(.secondary)
                        Text(self.linkSummary)
                    }
                    if let members = self.info?.members, !members.isEmpty {
                        GridRow {
                            Text("Shared With").foregroundStyle(.secondary)
                            Text(members.filter { !$0.isOwner }.map { "\($0.displayName) (\($0.role == .editor ? "Editor" : "Viewer"))" }
                                .joined(separator: ", "))
                        }
                    }
                }
            } else {
                ProgressView()
            }
            HStack {
                Button("View on Attic") {
                    Task {
                        if let url = await self.client.webURL(for: self.itemID) {
                            #if os(macOS)
                                NSWorkspace.shared.open(url)
                            #endif
                        }
                    }
                }
                Spacer()
                Button("Done", action: self.onDone).keyboardShortcut(.defaultAction)
            }
        }
        .task {
            self.item = try? await self.client.item(self.itemID)
            self.info = try? await self.client.sharing(of: self.itemID)
            if self.item?.kind == .file { self.versions = (try? await self.client.versions(of: self.itemID)) ?? [] }
        }
    }

    private var linkSummary: String {
        let links = self.info?.links ?? []
        guard let first = links.first else { return String(localized: "None") }
        var text = links.count == 1 ? String(localized: "1 link") : String(localized: "\(links.count) links")
        if let expires = first.expiresAt { text += " · " + String(localized: "expires \(expires.formatted(date: .abbreviated, time: .omitted))") }
        text += " · " + String(localized: "opened \(first.downloadCount) times")
        return text
    }
}

/// "Version History": earlier versions, each restorable.
struct VersionHistoryView: View {
    let client: AtticClient
    let itemID: UUID
    let onDone: () -> Void

    @State private var versions: [VersionDTO] = []
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Version History").font(.title2.bold())
            if self.versions.isEmpty {
                Text("There are no earlier versions of this file.").foregroundStyle(.secondary)
            }
            ForEach(self.versions, id: \.contentVersion) { version in
                HStack {
                    VStack(alignment: .leading) {
                        Text(version.createdAt, format: .dateTime)
                        Text(version.size.formattedFileSize).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Restore") {
                        Task {
                            do {
                                _ = try await self.client.restoreVersion(version.contentVersion, of: self.itemID)
                                self.onDone()
                            } catch {
                                self.error = error.localizedDescription
                            }
                        }
                    }
                }
            }
            if let error { Text(error).foregroundStyle(.red).font(.callout) }
            HStack {
                Text("Restoring keeps the current version in this list.").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Done", action: self.onDone).keyboardShortcut(.defaultAction)
            }
        }
        .task { self.versions = (try? await self.client.versions(of: self.itemID)) ?? [] }
    }
}

#if DEBUG
    import AtticSampleData

    #Preview("Working") {
        ActionProgress(title: "Making a link…")
    }

    #Preview("Message") {
        ActionMessage(title: "Attic is signed out", message: String(localized: "Open Attic to sign in again."), onDone: {})
    }

    #Preview("Private link") {
        PrivateLinkView(client: SampleData.client, itemID: SampleData.rootChildren[3].id, onDone: {})
    }

    #Preview("Share with") {
        ShareWithView(client: SampleData.client, itemID: SampleData.rootChildren[1].id, onDone: {})
    }

    #Preview("File info") {
        FileInfoView(client: SampleData.client, itemID: SampleData.rootChildren[3].id, onDone: {})
    }

    #Preview("Version history") {
        VersionHistoryView(client: SampleData.client, itemID: SampleData.rootChildren[4].id, onDone: {})
    }
#endif
