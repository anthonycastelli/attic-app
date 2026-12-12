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
    @State private var usePassword = false
    @State private var password = PrivateLinkPassword.suggest()
    @State private var allowDownload = true
    @State private var sharing: SharingInfoDTO?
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
                        Text("Tomorrow").tag(1)
                        Text("In 7 days").tag(7)
                        Text("In 30 days").tag(30)
                        Text("In 90 days").tag(90)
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
                                Text(member.isOwner ? "Owner" : member.role == .editor ? "Editor" : "Viewer")
                                    .foregroundStyle(.secondary)
                            }
                            .swipeActions {
                                if !member.isOwner, let space = self.sharing?.spaceID {
                                    Button("Remove", role: .destructive) {
                                        Task {
                                            try? await self.model.client?.removeMember(member.userID, from: space)
                                            await self.loadSharing()
                                        }
                                    }
                                }
                            }
                        }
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
                            Button("Add") { Task { await self.share() } }
                                .disabled(self.username.isEmpty)
                        }
                    } header: {
                        Text("Share with family")
                    } footer: {
                        Text("They'll see the folder at the top of their Attic.")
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

    static func initials(_ name: String) -> String {
        name.split(separator: " ").prefix(2).compactMap(\.first).map(String.init).joined().uppercased()
    }

    private func loadSharing() async {
        self.sharing = try? await self.model.client?.sharing(of: self.item.id)
    }

    private func createAndCopy() async {
        guard let client = self.model.client else { return }
        do {
            let link = if !self.usePassword, self.days == 30, self.allowDownload {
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

    private func share() async {
        do {
            self.sharing = try await self.model.client?.share(self.item.id, with: self.username, role: self.role)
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
