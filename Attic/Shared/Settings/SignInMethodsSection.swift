import AtticAPI
import AtticKit
import AuthenticationServices
import SwiftUI

/// Account › Sign-in methods: the password plus any connected Google or Apple account,
/// and buttons to connect one.
struct SignInMethodsSection: View {
    @Environment(AppModel.self) private var model
    @Environment(\.webAuthenticationSession) private var webAuthenticationSession
    @State private var identities: [IdentityDTO] = []
    @State private var info: ServerInfo?
    @State private var appleNonce: String?
    @State private var error: String?
    @State private var removing: IdentityDTO?

    var body: some View {
        Section {
            LabeledContent("Password", value: String(localized: "Always works"))
            ForEach(self.identities, id: \.id) { identity in
                HStack {
                    VStack(alignment: .leading) {
                        Text(identity.provider == .apple ? "Apple" : "Google")
                        if let email = identity.email {
                            Text(email).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    Button("Remove", role: .destructive) { self.removing = identity }
                }
            }
            if self.canConnect(.apple) {
                #if os(macOS)
                    // Developer ID apps can't have Sign in with Apple; the web page can.
                    if let account = self.accountPage {
                        LabeledContent("Apple") {
                            Link("Connect on the Web", destination: account)
                        }
                    }
                #else
                    AppleSignInButton(label: .continue, onRequest: { self.appleNonce = ProviderSignIn.prepare($0) }) { result in
                        Task { await self.linkApple(result) }
                    }
                    .frame(maxWidth: Self.buttonWidth)
                #endif
            }
            if self.canConnect(.google) {
                GoogleSignInButton(title: "Connect Google") { Task { await self.linkGoogle() } }
                    .frame(maxWidth: Self.buttonWidth)
            }
            if let account = self.passkeysPage {
                LabeledContent("Passkeys") {
                    Link("Manage on the Web", destination: account)
                }
            }
            if let error {
                Text(error).foregroundStyle(.red).font(.callout)
            }
        } header: {
            Text("Sign-in methods")
        } footer: {
            Text(self.passkeysPage == nil
                ? "Connect Google or Apple to sign in with it on your other devices. Two-factor still applies."
                : "Connect Google or Apple to sign in with it on your other devices; two-factor still applies. A passkey, added on the web, skips the two-factor code.")
        }
        .task { await self.load() }
        .confirmationDialog(
            "Remove \(self.removing?.provider == .apple ? "Apple" : "Google")?",
            isPresented: Binding(get: { self.removing != nil }, set: { if !$0 { self.removing = nil } }),
            titleVisibility: .visible,
        ) {
            Button("Remove", role: .destructive) { Task { await self.remove() } }
        } message: {
            Text("You won't be able to sign in with it until you connect it again.")
        }
    }

    /// Full width in an iPhone list, like every other row; a button's width on a Mac.
    #if os(iOS)
        static let buttonWidth: CGFloat = .infinity
    #else
        static let buttonWidth: CGFloat = 280
    #endif

    /// Passkeys are added in a browser, on Account at the public address the apps sign in at.
    private var passkeysPage: URL? {
        guard self.info?.passkeys == true else { return nil }
        return self.accountPage
    }

    /// Account on the web, at the public address the apps sign in at.
    private var accountPage: URL? {
        self.info?.remoteURL?.appending(path: "account")
    }

    private func canConnect(_ provider: SignInProvider) -> Bool {
        guard self.info?.signInProviders?.contains(provider) == true,
              !self.identities.contains(where: { $0.provider == provider })
        else { return false }
        return provider == .apple || self.info?.remoteURL != nil
    }

    private func load() async {
        guard let client = self.model.client else { return }
        self.info = try? await client.serverInfo()
        if let identities = try? await client.identities() { self.identities = identities }
    }

    private func linkApple(_ result: Result<ASAuthorization, any Error>) async {
        guard let client = self.model.client else { return }
        do {
            guard let token = try ProviderSignIn.appleIdentityToken(result), let nonce = self.appleNonce else { return }
            self.identities.append(try await client.linkApple(identityToken: token, nonce: nonce))
            self.error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func linkGoogle() async {
        guard let client = self.model.client else { return }
        do {
            let url = try await client.googleLinkStart()
            switch try await ProviderSignIn.openBrowser(url, using: self.webAuthenticationSession) {
            case .linked, .code:
                self.error = nil
                await self.load()
            case let .failed(message):
                self.error = message
            case .cancelled:
                break
            }
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func remove() async {
        guard let client = self.model.client, let identity = self.removing else { return }
        do {
            try await client.removeIdentity(identity.id)
            self.identities.removeAll { $0.id == identity.id }
            self.error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }
}

#if DEBUG
    #Preview {
        Form { SignInMethodsSection() }
            .formStyle(.grouped)
            .environment(PreviewData.model)
    }
#endif
