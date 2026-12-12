import AtticAPI
import AtticKit
import AtticUI
import SwiftUI

/// "Admin": the people on the server, their storage, and inviting someone new. The full
/// console is on the web.
struct AdminSettings: View {
    @Environment(AppModel.self) private var model
    @State private var users: [UserDTO] = []
    @State private var storage: StorageReport?
    @State private var inviting = false
    @State private var invite: AdminCreatedUser?
    @State private var error: String?

    var body: some View {
        if let storage {
            Section("Storage") {
                LabeledContent("Used by Attic", value: storage.atticUsedBytes.formattedFileSize)
                LabeledContent("Free on disk", value: storage.volumeFreeBytes.formattedFileSize)
            }
        }
        Section("People") {
            ForEach(self.users) { user in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(user.displayName)
                        Text(user.role.rawValue.capitalized).foregroundStyle(.secondary)
                        if user.status != .active {
                            Text(user.status == .invited ? "Invited" : "Turned off")
                                .font(.caption)
                                .padding(.horizontal, 6)
                                .background(.quaternary, in: .capsule)
                        }
                    }
                    if user.status != .invited { QuotaBar(user: user) }
                }
            }
            Button("Invite Person…") { self.inviting = true }
        }
        if let invite {
            Section("Invitation for \(invite.user.displayName)") {
                LabeledContent("Code") { Text(invite.inviteCode).monospaced().textSelection(.enabled) }
                LabeledContent("Link") { Text(invite.inviteURL.absoluteString).textSelection(.enabled).lineLimit(1) }
                Text("The code works once, for 14 days. Opening the link on a device with Attic fills in the server.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        Section {
            if let url = self.model.account?.lanURL?.appending(path: "admin") {
                Link("Open the Admin Console", destination: url)
            }
        } footer: {
            Text("Quotas, links, health and the server's settings are in the console on the web.")
        }
        if let error { Text(error).foregroundStyle(.red) }
        EmptyView()
            .task { await self.load() }
            .sheet(isPresented: self.$inviting) {
                InviteSheet { request in
                    do {
                        self.invite = try await self.model.client?.adminCreateUser(request)
                        await self.load()
                        return nil
                    } catch {
                        return error.localizedDescription
                    }
                }
            }
    }

    private func load() async {
        guard let client = self.model.client else { return }
        do {
            self.users = try await client.adminUsers()
            self.storage = try await client.adminStorage()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

struct InviteSheet: View {
    let onInvite: (AdminCreateUserRequest) async -> String?
    @Environment(\.dismiss) private var dismiss
    @State private var displayName = ""
    @State private var username = ""
    @State private var quotaGB = ""
    @State private var makeAdmin = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                TextField("Name", text: self.$displayName)
                TextField("Username", text: self.$username)
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    #endif
                TextField("Quota in GB (empty for the default)", text: self.$quotaGB)
                Toggle("Admin", isOn: self.$makeAdmin)
                if let error { Text(error).foregroundStyle(.red) }
            }
            .formStyle(.grouped)
            .navigationTitle("Invite Person")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { self.dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Invite") {
                        Task {
                            let quota = Double(self.quotaGB).map { Int64($0 * 1e9) }
                            let request = AdminCreateUserRequest(
                                username: self.username,
                                displayName: self.displayName.isEmpty ? self.username : self.displayName,
                                role: self.makeAdmin ? .admin : .member,
                                quotaBytes: quota,
                            )
                            if let error = await self.onInvite(request) { self.error = error } else { self.dismiss() }
                        }
                    }
                    .disabled(self.username.isEmpty)
                }
            }
        }
        .frame(minWidth: 360, minHeight: 280)
    }
}
