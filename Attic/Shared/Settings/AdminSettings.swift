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
    @State private var invite: InviteDetails?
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
                PersonRow(user: user)
                    .contextMenu { self.actions(for: user) }
                    #if os(iOS)
                    .swipeActions { self.actions(for: user, short: true) }
                    #endif
            }
            // Sheets and loading hang off this row: a Section inside the caller's Form can't present.
            Button("Invite Someone…", systemImage: "person.badge.plus") { self.inviting = true }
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
                            guard let created = try await self.model.client?.adminCreateUser(request) else { return nil }
                            await self.load()
                            // The link sheet follows once this one has gone.
                            Task {
                                try? await Task.sleep(for: .milliseconds(450))
                                self.invite = InviteDetails(user: created.user, code: created.inviteCode, url: created.inviteURL)
                            }
                            return nil
                        } catch {
                            return error.localizedDescription
                        }
                    }
                }
                .sheet(item: self.$invite) { invite in
                    InviteLinkSheet(invite: invite)
                }
        } header: {
            Text("People")
        } footer: {
            #if os(iOS)
            Text("Swipe left on someone to send a new invite link or set a new password.")
            #else
            Text("Control-click someone to send a new invite link or set a new password.")
            #endif
        }
        if let notice {
            Label(notice, systemImage: "checkmark.circle.fill")
                .foregroundStyle(.secondary)
        }
        Section {
            if let url = (self.model.account?.homeWebURL ?? self.model.account?.lanURL)?.appending(path: "admin") {
                Link(destination: url) {
                    Label("Open the Admin Console", systemImage: "safari")
                }
            }
        } footer: {
            Text("Quotas, links, health and the server's settings are in the console on the web.")
        }
        if let error {
            Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
        }
    }

    @ViewBuilder
    /// `short`: swipe buttons, whose labels sit under the symbol and never take an ellipsis.
    private func actions(for user: UserDTO, short: Bool = false) -> some View {
        if self.canResetInvite(of: user) {
            Button(short ? "Invite Link" : user.status == .invited ? "New Invite Link…" : "Send Invite Link…", systemImage: "envelope") {
                Task { await self.resetInvite(of: user) }
            }
            .tint(.accentColor)
        }
        if self.canSetPassword(of: user) {
            Button(short ? "Password" : "Set Password…", systemImage: "key") { self.settingPassword = user }
                .tint(.orange)
        }
    }

    /// Admins can set members' passwords; the owner can set anyone's but their own.
    private func canSetPassword(of user: UserDTO) -> Bool {
        guard let me = self.model.account?.user, me.id != user.id else { return false }
        return user.role == .member || me.role == .owner
    }

    /// A new invite replaces the old code. For someone who joined it doubles as a password
    /// reset they finish themselves, so it follows the same rule; the owner is never reset.
    private func canResetInvite(of user: UserDTO) -> Bool {
        user.role != .owner && (user.status == .invited || self.canSetPassword(of: user))
    }

    private func resetInvite(of user: UserDTO) async {
        do {
            guard let new = try await self.model.client?.adminResetInvite(of: user.id) else { return }
            self.invite = InviteDetails(user: user, code: new.inviteCode, url: new.inviteURL)
            self.error = nil
        } catch {
            self.error = error.localizedDescription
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

/// One person in Admin › People: initials, name, role, and their storage once they've joined.
struct PersonRow: View {
    let user: UserDTO

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Text(Initials.of(self.user.displayName))
                .font(.callout.weight(.semibold))
                .foregroundStyle(.tint)
                .frame(width: 32, height: 32)
                .background(.tint.opacity(0.15), in: .circle)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(self.user.displayName)
                    Text(self.user.role.label).foregroundStyle(.secondary)
                    if self.user.status != .active {
                        Text(self.user.status == .invited ? "Invited" : "Turned Off")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(self.user.status == .invited ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 1)
                            .background(.quaternary, in: .capsule)
                    }
                }
                if self.user.status == .invited {
                    Text("Hasn't joined yet").font(.caption).foregroundStyle(.secondary)
                } else {
                    QuotaBar(user: self.user)
                }
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}

extension UserRole {
    var label: String {
        switch self {
        case .owner: String(localized: "Owner")
        case .admin: String(localized: "Admin")
        case .member: String(localized: "Member")
        case .guest: String(localized: "Guest")
        }
    }
}

enum Initials {
    static func of(_ name: String) -> String {
        name.split(separator: " ").prefix(2).compactMap(\.first).map(String.init).joined().uppercased()
    }
}

/// An invite ready to send: the person, the one-time code and the web Join link.
struct InviteDetails: Identifiable, Hashable {
    let user: UserDTO
    let code: String
    let url: URL

    var id: String { self.code }
}

/// "Invite Ready": the link to send, with Copy and Share. The link opens the server's Join
/// page in any browser, where they choose a password; Attic reads it too, pasted in.
struct InviteLinkSheet: View {
    let invite: InviteDetails
    @Environment(\.dismiss) private var dismiss
    @State private var copied = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(spacing: 10) {
                        Image(systemName: "envelope.open.fill")
                            .font(.system(size: 40))
                            .foregroundStyle(.tint)
                            .symbolRenderingMode(.hierarchical)
                            .accessibilityHidden(true)
                        Text("Invite \(self.invite.user.displayName)")
                            .font(.title2.bold())
                            .multilineTextAlignment(.center)
                        Text("Send them this link. It opens in any browser, where they choose a password; then they sign in to Attic on their devices.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                }
                Section {
                    Text(self.invite.url.absoluteString)
                        .font(.callout.monospaced())
                        .textSelection(.enabled)
                        .lineLimit(2)
                        .truncationMode(.middle)
                    LabeledContent("Code") {
                        Text(self.invite.code).monospaced().textSelection(.enabled)
                    }
                } header: {
                    Text("Invite Link")
                } footer: {
                    Text("Works once, for 14 days. They can also paste the link or type the code into Attic.")
                }
                Section {
                    Button(self.copied ? "Copied" : "Copy Link", systemImage: self.copied ? "checkmark" : "document.on.document") {
                        Pasteboard.copy(self.invite.url)
                        withAnimation(.snappy) { self.copied = true }
                    }
                    .contentTransition(.symbolEffect(.replace))
                    ShareLink(item: self.invite.url,
                              subject: Text("Join \(self.invite.user.displayName)'s Attic"),
                              message: Text("Here's your invite to our Attic. Open the link to choose a password.")) {
                        Label("Share Invite…", systemImage: "square.and.arrow.up")
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Invite Ready")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { self.dismiss() } }
            }
            .task(id: self.copied) {
                guard self.copied else { return }
                try? await Task.sleep(for: .seconds(2))
                withAnimation(.snappy) { self.copied = false }
            }
        }
        #if os(macOS)
        .frame(width: 440)
        .fixedSize(horizontal: false, vertical: true)
        #else
        .presentationDetents([.large])
        #endif
    }
}

enum Pasteboard {
    static func copy(_ url: URL) {
        #if os(iOS)
            UIPasteboard.general.url = url
        #else
            NSPasteboard.general.clearContents()
            NSPasteboard.general.writeObjects([url as NSURL])
            NSPasteboard.general.setString(url.absoluteString, forType: .string)
        #endif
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
    @State private var isWorking = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: self.$displayName, prompt: Text("Optional"))
                        .textContentType(.name)
                    TextField("Username", text: self.$username, prompt: Text("Required"))
                        .textContentType(.username)
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        #endif
                } footer: {
                    Text("They sign in with the username. You'll get a link to send them next.")
                }
                Section {
                    LabeledContent("Storage limit") {
                        HStack(spacing: 4) {
                            TextField("Storage limit", text: self.$quotaGB, prompt: Text("Default"))
                                .labelsHidden()
                                .multilineTextAlignment(.trailing)
                                #if os(iOS)
                                .keyboardType(.decimalPad)
                                #endif
                            Text("GB").foregroundStyle(.secondary)
                        }
                    }
                    Toggle("Admin", isOn: self.$makeAdmin)
                } footer: {
                    Text("Admins can invite people and set passwords. Leave the limit empty for the server's default.")
                }
                if let error {
                    Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Invite Someone")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { self.dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if self.isWorking {
                        ProgressView().controlSize(.small)
                    } else {
                        Button("Invite", action: self.submit)
                            .disabled(self.username.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
            }
            .onSubmit(self.submit)
        }
        #if os(macOS)
        .frame(width: 420)
        .fixedSize(horizontal: false, vertical: true)
        #endif
    }

    private func submit() {
        let username = self.username.trimmingCharacters(in: .whitespaces)
        guard !username.isEmpty, !self.isWorking else { return }
        Task {
            self.isWorking = true
            defer { self.isWorking = false }
            let quota = Double(self.quotaGB.replacingOccurrences(of: ",", with: ".")).map { Int64($0 * 1e9) }
            let name = self.displayName.trimmingCharacters(in: .whitespaces)
            let request = AdminCreateUserRequest(
                username: username,
                displayName: name.isEmpty ? username : name,
                role: self.makeAdmin ? .admin : .member,
                quotaBytes: quota,
            )
            if let error = await self.onInvite(request) { self.error = error } else { self.dismiss() }
        }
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
                if let error {
                    Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Set Password for \(self.user.displayName)")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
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
        #if os(macOS)
        .frame(width: 420)
        .fixedSize(horizontal: false, vertical: true)
        #endif
    }
}

#if DEBUG
    import AtticSampleData

    #Preview("Admin") {
        Form { AdminSettings() }
            .formStyle(.grouped)
            .environment(PreviewData.model)
    }

    #Preview("Person") {
        List {
            PersonRow(user: SampleData.user)
            PersonRow(user: SampleData.riley)
        }
    }

    #Preview("Invite ready") {
        InviteLinkSheet(invite: PreviewData.invite)
    }

    #Preview("Invite") {
        InviteSheet { _ in nil }
    }

    #Preview("Set password") {
        SetPasswordSheet(user: SampleData.riley) { _, _ in nil }
    }
#endif
