import AtticAPI
import AtticKit
import SwiftUI

/// The iPhone share sheet: the link with its options, and sharing a folder with people.
struct ShareLinkSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let item: ItemDTO

    @State private var link: ShareLinkDTO?
    @State private var days = 30
    /// The person's own choice from Settings: the plain link uses it, so it's the picker's start.
    @State private var preferredDays: Int?
    /// The admin's longest allowed, so choices past it can't be picked; `nil` until loaded.
    @State private var preferences: LinkPreferencesDTO?
    @State private var usePassword = false
    @State private var password = PrivateLinkPassword.suggest()
    @State private var allowDownload = true
    @State private var sharing: SharingInfoDTO?
    /// The server's other accounts; `nil` until loaded, or from a server without the list.
    @State private var people: [PersonDTO]?
    @State private var username = ""
    @State private var role: SpaceRole = .editor
    @State private var copied = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(self.item.name).font(.headline)
                        Text(self.item.kind == .folder ? String(localized: "Folder") : self.item.size.formattedFileSize)
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    if let link {
                        Text(link.url.absoluteString.replacingOccurrences(of: "https://", with: ""))
                            .font(.callout.monospaced())
                            .textSelection(.enabled)
                        if link.isHomeOnly {
                            Text("Works only on your home network until remote access is set up.")
                                .font(.caption).foregroundStyle(.orange)
                        }
                    }
                    Button(self.copied ? "Copied" : "Copy Link", systemImage: self.copied ? "checkmark" : "link") {
                        Task { await self.createAndCopy() }
                    }
                    .bold()
                }
                Section("Link options") {
                    Picker("Expires", selection: self.$days) {
                        ForEach([1, 7, 30, 60, 90, 0], id: \.self) { days in
                            Text(Self.expiryLabel(days))
                                .tag(days)
                                .selectionDisabled(!(self.preferences?.allows(days) ?? true))
                        }
                    }
                    Toggle("Password", isOn: self.$usePassword)
                    if self.usePassword {
                        HStack {
                            TextField("Password", text: self.$password).monospaced()
                            Button("Copy") { UIPasteboard.general.string = self.password }
                        }
                    }
                    Toggle("Allow downloads", isOn: self.$allowDownload)
                }
                if self.item.kind == .folder {
                    Section {
                        ForEach(self.sharing?.members ?? [], id: \.userID) { member in
                            HStack {
                                Text(Self.initials(member.displayName))
                                    .font(.caption.bold())
                                    .frame(width: 32, height: 32)
                                    .background(.tint.opacity(0.18), in: .circle)
                                Text(member.displayName)
                                Spacer()
                                Text(member.isOwner ? "Owner" : member.role == .editor ? "Can edit" : "Can view")
                                    .foregroundStyle(.secondary)
                            }
                            .swipeActions {
                                if !member.isOwner, self.sharing?.canInvite != false, let space = self.sharing?.spaceID {
                                    Button("Remove", role: .destructive) {
                                        Task {
                                            try? await self.model.client?.removeMember(member.userID, from: space)
                                            await self.loadSharing()
                                        }
                                    }
                                }
                            }
                        }
                        self.addPerson
                    } header: {
                        Text("Share with family")
                    } footer: {
                        Text(self.sharing?.canInvite == false
                            ? "This folder is inside a shared folder, so it's shared with the same people. Open the shared folder to change who has it."
                            : "They'll see the folder at the top of their Attic. Editors can change files; viewers can only open them.")
                    }
                }
                if let error { Text(error).foregroundStyle(.red) }
            }
            .navigationTitle("Share")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark") { self.dismiss() }
                }
            }
            .task { await self.loadSharing() }
        }
        .presentationDetents([.medium, .large])
    }

    /// People who don't have the folder yet.
    private var available: [PersonDTO] {
        let members = Set((self.sharing?.members ?? []).map(\.userID))
        return (self.people ?? []).filter { !members.contains($0.id) }
    }

    /// The picked person, or the first one who can still be added.
    private var chosen: Binding<String> {
        Binding(
            get: { self.available.contains { $0.username == self.username } ? self.username : self.available.first?.username ?? "" },
            set: { self.username = $0 },
        )
    }

    @ViewBuilder private var addPerson: some View {
        if self.sharing?.canInvite == false {
            EmptyView()
        } else if let people {
            if people.isEmpty {
                Text("No one else has an account on this server yet. An admin can invite people in Admin › People.")
                    .foregroundStyle(.secondary)
            } else if self.available.isEmpty {
                Text("Everyone on this server already has this folder.").foregroundStyle(.secondary)
            } else {
                Picker("Person", selection: self.chosen) {
                    ForEach(self.available) { person in
                        Text(person.displayName).tag(person.username)
                    }
                }
                Picker("Access", selection: self.$role) {
                    Text("Can edit").tag(SpaceRole.editor)
                    Text("Can view").tag(SpaceRole.viewer)
                }
                Button("Add", systemImage: "person.badge.plus") {
                    Task { await self.share(self.chosen.wrappedValue) }
                }
            }
        } else {
            // A server from before the list: type the username.
            HStack {
                TextField("Username", text: self.$username)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Picker("", selection: self.$role) {
                    Text("Editor").tag(SpaceRole.editor)
                    Text("Viewer").tag(SpaceRole.viewer)
                }
                .labelsHidden()
                .fixedSize()
                Button("Add") { Task { await self.share(self.username) } }
                    .disabled(self.username.isEmpty)
            }
        }
    }

    static func expiryLabel(_ days: Int) -> String {
        switch days {
        case 0: String(localized: "Never")
        case 1: String(localized: "Tomorrow")
        default: String(localized: "In \(days) days")
        }
    }

    static func initials(_ name: String) -> String {
        name.split(separator: " ").prefix(2).compactMap(\.first).map(String.init).joined().uppercased()
    }

    private func loadSharing() async {
        if self.preferredDays == nil, let preferences = try? await self.model.client?.linkPreferences() {
            self.preferences = preferences
            self.preferredDays = preferences.publicLinkExpiryDays
            if self.link == nil { self.days = preferences.publicLinkExpiryDays }
        }
        self.sharing = try? await self.model.client?.sharing(of: self.item.id)
        if self.item.kind == .folder, self.people == nil {
            self.people = try? await self.model.client?.people()
        }
    }

    private func createAndCopy() async {
        guard let client = self.model.client else { return }
        do {
            let link = if !self.usePassword, self.days == (self.preferredDays ?? 30), self.allowDownload {
                // The defaults: the same plain link Copy Link gives everywhere.
                try await client.copyLink(for: self.item.id)
            } else {
                try await client.createLink(for: self.item.id, CreateShareLinkRequest(
                    kind: self.usePassword ? .private : .public,
                    password: self.usePassword ? self.password : nil,
                    expiresInDays: self.days,
                    allowDownload: self.allowDownload,
                ))
            }
            self.link = link
            UIPasteboard.general.url = link.url
            ActivityLog.record(.linkCopied, name: self.item.name)
            self.copied = true
            self.error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func share(_ username: String) async {
        guard !username.isEmpty else { return }
        do {
            self.sharing = try await self.model.client?.share(self.item.id, with: username, role: self.role)
            self.username = ""
            self.error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }
}

enum PrivateLinkPassword {
    /// Three groups of easy-to-read letters and digits.
    static func suggest() -> String {
        let letters = Array("abcdefghjkmnpqrstuvwxyz23456789")
        return (0 ..< 3).map { _ in String((0 ..< 4).map { _ in letters.randomElement()! }) }.joined(separator: "-")
    }
}

#if DEBUG
    #Preview {
        ShareLinkSheet(item: PreviewData.file)
            .environment(PreviewData.model)
    }
#endif
