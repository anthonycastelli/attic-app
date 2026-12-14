import AtticKit
import AuthenticationServices
import SwiftUI

/// "Sign In": username, password and, when the account has it, a two-factor code.
struct SignInView: View {
    @Bindable var signIn: SignInModel
    var onBack: () -> Void
    var onSignedIn: (AtticClient) async -> Void
    @FocusState private var focus: Field?
    @Environment(\.webAuthenticationSession) private var webAuthenticationSession

    enum Field {
        case username, password, code
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 4) {
                Text(self.signIn.inviteCode == nil ? "Sign In" : "Join \(self.signIn.serverName)")
                    .font(.largeTitle.bold())
                HStack(spacing: 6) {
                    // The heading already names the server when joining.
                    Text(self.signIn.inviteCode == nil
                        ? "\(self.signIn.probe?.info.name ?? "") · \(self.signIn.serverHost)"
                        : "You were invited. Choose a password for your account on \(self.signIn.serverHost).")
                        .foregroundStyle(.secondary)
                    Button("Change…", action: self.onBack)
                        .buttonStyle(.link)
                }
            }

            Form {
                if let pending = self.signIn.pendingProvider {
                    Text("Signed in with \(pending.name). Enter the code from your authenticator app to finish.")
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    if self.signIn.inviteCode == nil {
                        TextField("Username:", text: self.$signIn.username)
                            .textContentType(.username)
                            .focused(self.$focus, equals: .username)
                    }
                    SecureField(self.signIn.inviteCode == nil ? "Password:" : "Choose a password:", text: self.$signIn.password)
                        .textContentType(self.signIn.inviteCode == nil ? .password : .newPassword)
                        .focused(self.$focus, equals: .password)
                }
                if self.signIn.needsTwoFactor {
                    TextField("Two-factor code:", text: self.$signIn.twoFactorCode)
                        .textContentType(.oneTimeCode)
                        .focused(self.$focus, equals: .code)
                }
            }
            .formStyle(.columns)
            .onSubmit { self.submit() }

            if self.signIn.pendingProvider == nil, self.signIn.offersOtherWays {
                VStack(spacing: 8) {
                    if self.signIn.offersPasskey {
                        PasskeySignInButton {
                            Task { await self.finish(self.signIn.signInWithPasskey(using: self.webAuthenticationSession)) }
                        }
                    }
                    if self.signIn.offersApple {
                        AppleBrowserSignInButton {
                            Task { await self.finish(self.signIn.signInInBrowser(.apple, using: self.webAuthenticationSession)) }
                        }
                    }
                    if self.signIn.offersGoogle {
                        GoogleSignInButton {
                            Task { await self.finish(self.signIn.signInWithGoogle(using: self.webAuthenticationSession)) }
                        }
                    }
                }
                .frame(maxWidth: 280)
                .frame(maxWidth: .infinity)
                .disabled(self.signIn.isWorking)
            }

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
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
                    .font(.callout)
            }

            HStack {
                if self.signIn.pendingProvider != nil {
                    Button("Use Password Instead") { self.signIn.cancelProvider() }
                } else {
                    Button("Back", action: self.onBack)
                }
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
        Task { await self.finish(self.signIn.signIn()) }
    }

    private func finish(_ client: AtticClient?) async {
        if let client { await self.onSignedIn(client) }
    }
}

#if DEBUG
    #Preview {
        SignInView(signIn: PreviewData.signIn, onBack: {}, onSignedIn: { _ in })
            .frame(width: 460)
    }
#endif
