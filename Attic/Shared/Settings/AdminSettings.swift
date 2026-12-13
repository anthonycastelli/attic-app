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
    @State private var settingPassword: UserDTO?
    @State private var notice: String?
    @State private var error: String?

    var body: some View {
        if let storage {
            Section("Storage") {
                LabeledContent("Used by Attic", value: storage.atticUsedBytes.formattedFileSize)
                LabeledContent("Free on disk", value: storage.volumeFreeBytes.formattedFileSize)
            }
        }
        Section {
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
                .contextMenu {
                    if self.canSetPassword(of: user) {
                        Button("Set Password…") { self.settingPassword = user }
                    }
                }
                #if os(iOS)
                .swipeActions {
                    if self.canSetPassword(of: user) {
                        Button("Set Password") { self.settingPassword = user }.tint(.accentColor)
                    }
                }
                #endif
            }
            // Sheets and loading hang off this row: a Section inside the caller's Form can't present.
            Button("Invite Person…") { self.inviting = true }
                .task { await self.load() }
                .sheet(item: self.$settingPassword) { user in
                    SetPasswordSheet(user: user) { password, signOut in
                        do {
                            try await self.model.client?.adminSetPassword(of: user.id, to: password, signOutDevices: signOut)
                            self.notice = String(localized: "\(user.displayName)'s password is set. Let them know the new one.")
                            await self.load()
                            return nil
                        } catch {
                            return error.localizedDescription
                        }
                    }
                }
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
        } header: {
            Text("People")
        } footer: {
            #if os(iOS)
            Text("Swipe left on someone to set a new password for them.")
            #else
            Text("Control-click someone to set a new password for them.")
            #endif
        }
        if let notice {
            Text(notice).foregroundStyle(.secondary)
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
            if let url = (self.model.account?.homeWebURL ?? self.model.account?.lanURL)?.appending(path: "admin") {
                Link("Open the Admin Console", destination: url)
            }
        } footer: {
            Text("Quotas, links, health and the server's settings are in the console on the web.")
        }
        if let error { Text(error).foregroundStyle(.red) }
    }

    /// Admins can set members' passwords; the owner can set anyone's but their own.
    private func canSetPassword(of user: UserDTO) -> Bool {
        guard let me = self.model.account?.user, me.id != user.id else { return false }
        return user.role == .member || me.role == .owner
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

/// "Set Password": a new password for someone who forgot theirs. There's no email reset.
struct SetPasswordSheet: View {
    let user: UserDTO
    let onSet: (String, Bool) async -> String?
    @Environment(\.dismiss) private var dismiss
    @State private var password = ""
    @State private var confirm = ""
    @State private var signOutDevices = true
    @State private var error: String?
    @State private var isWorking = false

    private var canSet: Bool { self.password.count >= 10 && self.password == self.confirm && !self.isWorking }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    SecureField("New password", text: self.$password)
                        .textContentType(.newPassword)
                    SecureField("Confirm password", text: self.$confirm)
                        .textContentType(.newPassword)
                } footer: {
                    Text(!self.confirm.isEmpty && self.password != self.confirm
                        ? "The two passwords don't match."
                        : "At least 10 characters. Tell \(self.user.displayName) what it is; they can change it later.")
                }
                Section {
                    Toggle("Sign out their devices", isOn: self.$signOutDevices)
                } footer: {
                    Text("Leave this on if someone else might know the old password. Two-factor and connected Google or Apple accounts don't change.")
                }
                if let error { Text(error).foregroundStyle(.red) }
            }
            .formStyle(.grouped)
            .navigationTitle("Set Password for \(self.user.displayName)")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { self.dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Set Password") {
                        Task {
                            self.isWorking = true
                            defer { self.isWorking = false }
                            if let error = await self.onSet(self.password, self.signOutDevices) { self.error = error } else { self.dismiss() }
                        }
                    }
                    .disabled(!self.canSet)
                }
            }
        }
        .frame(minWidth: 380, minHeight: 320)
    }
}
