import AtticAPI
import AtticKit
import AuthenticationServices
import CryptoKit
import Foundation
import SwiftUI

/// The pieces of Google and Apple sign-in the screens share: nonces, PKCE and reading
/// the `attic://auth` address the server sends the browser sheet back to.
enum ProviderSignIn {
    /// A random value, base64url without padding.
    static func randomToken(bytes: Int = 32) -> String {
        var data = Data(count: bytes)
        _ = data.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, bytes, $0.baseAddress!) }
        return self.base64URL(data)
    }

    static func base64URL(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    static func sha256Hex(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// PKCE S256: what goes in the start address for a verifier kept in the app.
    static func codeChallenge(for verifier: String) -> String {
        self.base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
    }

    /// Fills in a Sign in with Apple request and returns the raw nonce to send to the server.
    static func prepare(_ request: ASAuthorizationAppleIDRequest) -> String {
        let nonce = self.randomToken()
        request.requestedScopes = [.email]
        request.nonce = self.sha256Hex(nonce)
        return nonce
    }

    /// The identity token from a finished Sign in with Apple sheet; nil when the person cancelled.
    static func appleIdentityToken(_ result: Result<ASAuthorization, any Error>) throws -> String? {
        switch result {
        case let .success(authorization):
            guard let credential = authorization.credential as? ASAuthorizationAppleIDCredential,
                  let data = credential.identityToken, let token = String(data: data, encoding: .utf8)
            else { throw ProviderError(String(localized: "Apple didn't return a sign-in. Try again.")) }
            return token
        case let .failure(error):
            if (error as? ASAuthorizationError)?.code == .canceled { return nil }
            throw error
        }
    }

    /// What the server sent the browser sheet back with.
    enum Callback {
        case code(String)
        case linked(SignInProvider)
        case cancelled
        case failed(String)

        init(_ url: URL) {
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            let value = { (name: String) in items.first { $0.name == name }?.value }
            if let code = value("code") {
                self = .code(code)
            } else if let linked = value("linked").flatMap(SignInProvider.init(rawValue:)) {
                self = .linked(linked)
            } else if let error = value("error") {
                self = .failed(error)
            } else {
                self = .cancelled
            }
        }
    }

    /// Opens an address in the system's browser sheet and waits for `attic://auth`.
    /// Returns `.cancelled` when the person closes the sheet.
    static func openBrowser(_ url: URL, using session: WebAuthenticationSession) async throws -> Callback {
        do {
            let callback = try await session.authenticate(
                using: url,
                callbackURLScheme: BrowserSignIn.callbackScheme,
                preferredBrowserSession: .ephemeral,
            )
            return Callback(callback)
        } catch let error as ASWebAuthenticationSessionError where error.code == .canceledLogin {
            return .cancelled
        }
    }

    /// The public https address a browser can open for this server, if it has one.
    static func browserBase(for probe: ServerProbe) -> URL? {
        if probe.isPubliclyTrusted, probe.url.scheme == "https" { return probe.url }
        return probe.info.remoteURL
    }

    struct ProviderError: LocalizedError {
        let message: String
        init(_ message: String) { self.message = message }
        var errorDescription: String? { self.message }
    }
}

/// The black or white Sign in with Apple button, following the light or dark appearance.
struct AppleSignInButton: View {
    var label: SignInWithAppleButton.Label = .signIn
    var height: CGFloat = 36
    var onRequest: (ASAuthorizationAppleIDRequest) -> Void
    var onCompletion: (Result<ASAuthorization, any Error>) -> Void
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        SignInWithAppleButton(self.label, onRequest: self.onRequest, onCompletion: self.onCompletion)
            .signInWithAppleButtonStyle(self.colorScheme == .dark ? .white : .black)
            .frame(height: self.height)
    }
}

/// "Sign in with Apple" for the browser sheet on the Mac, where the system's button can't
/// run: Developer ID apps can't have the Sign in with Apple entitlement. Drawn like Apple's
/// own black or white button.
struct AppleBrowserSignInButton: View {
    var title: LocalizedStringKey = "Sign in with Apple"
    var height: CGFloat = 36
    var action: () -> Void
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let dark = self.colorScheme == .dark
        Button(action: self.action) {
            Label(self.title, systemImage: "apple.logo")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(dark ? .black : .white)
                .frame(maxWidth: .infinity, minHeight: self.height)
                .background(dark ? .white : .black, in: RoundedRectangle(cornerRadius: 6))
                .contentShape(RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
    }
}

/// "Sign in with Google", drawn the way Google asks: the multicolour G on white.
struct GoogleSignInButton: View {
    var title: LocalizedStringKey = "Sign in with Google"
    var height: CGFloat = 36
    var action: () -> Void

    var body: some View {
        Button(action: self.action) {
            HStack(spacing: 8) {
                Image("GoogleG")
                    .resizable()
                    .frame(width: 16, height: 16)
                Text(self.title)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Color(red: 0.12, green: 0.12, blue: 0.12))
            }
            .frame(maxWidth: .infinity, minHeight: self.height)
            .background(.white, in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color(red: 0.45, green: 0.47, blue: 0.46), lineWidth: 1))
            .contentShape(RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
    }
}

/// "Sign In with a Passkey": opens the server's passkey page in the browser sheet.
struct PasskeySignInButton: View {
    var height: CGFloat = 36
    var action: () -> Void

    var body: some View {
        Button(action: self.action) {
            Label("Sign In with a Passkey", systemImage: "person.badge.key.fill")
                .font(.system(size: 14, weight: .medium))
                .frame(maxWidth: .infinity, minHeight: self.height)
                .contentShape(RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.bordered)
        .buttonBorderShape(.roundedRectangle(radius: 6))
    }
}

#if DEBUG
    #Preview {
        VStack(spacing: 12) {
            AppleSignInButton(onRequest: { _ in }, onCompletion: { _ in })
            AppleBrowserSignInButton(action: {})
            GoogleSignInButton(action: {})
            PasskeySignInButton(action: {})
        }
        .padding()
        .frame(width: 320)
    }
#endif
