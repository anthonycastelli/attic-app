import AtticKit
import SwiftUI

/// "Sign In": username, password and, when the account has it, a two-factor code.
struct SignInView: View {
    @Bindable var signIn: SignInModel
    var onBack: () -> Void
    var onSignedIn: (AtticClient) async -> Void
    @FocusState private var focus: Field?

    enum Field {
        case username, password, code
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 4) {
                Text(self.signIn.inviteCode == nil ? "Sign In" : "Join")
                    .font(.largeTitle.bold())
                HStack(spacing: 6) {
                    Text("\(self.signIn.probe?.info.name ?? "") · \(self.signIn.serverHost)")
                        .foregroundStyle(.secondary)
                    Button("Change…", action: self.onBack)
                        .buttonStyle(.link)
                }
            }

            Form {
                if self.signIn.inviteCode == nil {
                    TextField("Username:", text: self.$signIn.username)
                        .textContentType(.username)
                        .focused(self.$focus, equals: .username)
                }
                SecureField(self.signIn.inviteCode == nil ? "Password:" : "Choose a password:", text: self.$signIn.password)
                    .textContentType(self.signIn.inviteCode == nil ? .password : .newPassword)
                    .focused(self.$focus, equals: .password)
                if self.signIn.needsTwoFactor {
                    TextField("Two-factor code:", text: self.$signIn.twoFactorCode)
                        .textContentType(.oneTimeCode)
                        .focused(self.$focus, equals: .code)
                }
            }
            .formStyle(.columns)
            .onSubmit { self.submit() }

            if let note = self.signIn.certificateNote {
                Label(note, systemImage: self.signIn.certificateSymbol)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Text("Your password goes only to your own server. This Mac appears in Account › Devices as “\(DeviceName.current)”, where you can sign it out.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if let error = self.signIn.error {
                Text(error).foregroundStyle(.red).font(.callout)
            }

            HStack {
                Button("Back", action: self.onBack)
                Spacer()
                if self.signIn.isWorking { ProgressView().controlSize(.small) }
                Button(self.signIn.inviteCode == nil ? "Sign In" : "Join", action: self.submit)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!self.signIn.canSignIn)
            }
        }
        .onAppear { self.focus = self.signIn.inviteCode == nil ? .username : .password }
        .onChange(of: self.signIn.needsTwoFactor) { _, needs in
            if needs { self.focus = .code }
        }
    }

    private func submit() {
        guard self.signIn.canSignIn else { return }
        Task {
            if let client = await self.signIn.signIn() {
                await self.onSignedIn(client)
            }
        }
    }
}
