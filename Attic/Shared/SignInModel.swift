import AtticAPI
import AtticKit
import AuthenticationServices
import Foundation
import Observation
import SwiftUI

/// The connect-and-sign-in steps, shared by the Mac and iPhone screens.
@Observable
final class SignInModel {
    var addressText = ""
    var probe: ServerProbe?
    var username = ""
    var password = ""
    var twoFactorCode = ""
    /// Set by an invite link: the person picks a password instead of typing one.
    var inviteCode: String?
    private(set) var needsTwoFactor = false
    private(set) var isWorking = false
    var error: String?
    /// A Google or Apple sign-in waiting for the two-factor code.
    private(set) var pendingProvider: PendingProvider?
    /// The raw nonce of the Sign in with Apple sheet that's open.
    private var appleNonce: String?

    enum PendingProvider {
        case apple(identityToken: String, nonce: String)
        /// A code from Google, or from Apple in the browser sheet on the Mac.
        case browser(SignInProvider, code: String, verifier: String)

        var name: String {
            switch self {
            case .apple, .browser(.apple, _, _): "Apple"
            case .browser(.google, _, _): "Google"
            }
        }
    }

    /// Sign in with Apple, unless the owner turned it off (or the server predates it). The
    /// Mac app is signed with Developer ID, which can't carry Sign in with Apple, so on a Mac
    /// it runs on the server's page in the browser sheet and needs a public address.
    var offersApple: Bool {
        guard self.inviteCode == nil, let probe, probe.info.signInProviders?.contains(.apple) == true else { return false }
        #if os(macOS)
            return ProviderSignIn.browserBase(for: probe) != nil
        #else
            return true
        #endif
    }

    /// Google needs a public address the browser sheet can open.
    var offersGoogle: Bool {
        guard self.inviteCode == nil, let probe, probe.info.signInProviders?.contains(.google) == true else { return false }
        return ProviderSignIn.browserBase(for: probe) != nil
    }

    /// Passkeys run in the browser sheet, at the public address they were added on.
    var offersPasskey: Bool {
        guard self.inviteCode == nil, let probe, probe.info.passkeys == true else { return false }
        return ProviderSignIn.browserBase(for: probe) != nil
    }

    /// Any sign-in besides the password.
    var offersOtherWays: Bool { self.offersApple || self.offersGoogle || self.offersPasskey }

    var serverHost: String { self.probe?.url.host() ?? "" }

    var canSignIn: Bool {
        if self.pendingProvider != nil { return !self.isWorking && self.twoFactorCode.count >= 6 }
        return !self.isWorking && !self.password.isEmpty
            && (self.inviteCode != nil || !self.username.isEmpty)
            && (!self.needsTwoFactor || self.twoFactorCode.count >= 6)
    }

    /// False for a plain http:// address, such as a dev server.
    var isEncrypted: Bool { self.probe?.url.scheme != "http" }

    /// The symbol beside the certificate line.
    var certificateSymbol: String { self.isEncrypted ? "lock.fill" : "lock.open" }

    /// The certificate line under the form.
    var certificateNote: String? {
        guard let probe else { return nil }
        if !self.isEncrypted {
            return String(localized: "\(self.serverHost) · not encrypted")
        }
        if probe.isPubliclyTrusted {
            return String(localized: "Certificate verified for \(self.serverHost)")
        }
        if let pin = probe.info.lanRootCertificate.flatMap(CertificateTrust.pin(ofDER:)) ?? probe.info.lanCertificatePin ?? probe.observedPin {
            return String(localized: "Certificate \(CertificateTrust.displayFingerprint(pin)) for \(self.serverHost) · this device will remember it")
        }
        return nil
    }

    /// A server picked from the list: a plain sign-in, whatever invite came before.
    func connect(to probe: ServerProbe) {
        self.probe = probe
        self.inviteCode = nil
        self.error = nil
    }

    /// The server's name for headings, such as "Join Smith Family Attic".
    var serverName: String { self.probe?.info.name ?? self.serverHost }

    /// Looks up a typed address or invite link.
    func connectToTypedAddress() async -> Bool {
        guard let url = ServerDiscovery.url(from: self.addressText) else {
            self.error = String(localized: "Enter an address like attic.example.com.")
            return false
        }
        // An invite fills in the code; a plain address clears one left from before.
        self.inviteCode = ServerDiscovery.invite(from: self.addressText)?.code
        self.isWorking = true
        defer { self.isWorking = false }
        do {
            self.probe = try await AtticClient.probe(url)
            self.error = nil
            return true
        } catch {
            self.error = String(localized: "No Attic server answered at \(url.host() ?? self.addressText).")
            return false
        }
    }

    func signIn() async -> AtticClient? {
        guard let probe else { return nil }
        if let pending = self.pendingProvider { return await self.finishProvider(pending, probe: probe) }
        self.isWorking = true
        defer { self.isWorking = false }
        do {
            let client = try await AtticClient.signIn(
                probe: probe,
                username: self.username.trimmingCharacters(in: .whitespaces),
                password: self.password,
                totpCode: self.needsTwoFactor ? self.twoFactorCode : nil,
                inviteCode: self.inviteCode,
                deviceName: DeviceName.current,
            )
            self.password = ""
            return client
        } catch let error as AtticClientError where error.code == .twoFactorRequired {
            self.needsTwoFactor = true
            self.error = nil
        } catch {
            self.error = error.localizedDescription
        }
        return nil
    }

    /// Goes back to the username and password.
    func cancelProvider() {
        self.pendingProvider = nil
        self.needsTwoFactor = false
        self.twoFactorCode = ""
    }

    // MARK: Apple

    func prepareApple(_ request: ASAuthorizationAppleIDRequest) {
        self.appleNonce = ProviderSignIn.prepare(request)
    }

    func completeApple(_ result: Result<ASAuthorization, any Error>) async -> AtticClient? {
        guard let probe else { return nil }
        do {
            guard let token = try ProviderSignIn.appleIdentityToken(result), let nonce = self.appleNonce else { return nil }
            return await self.finishProvider(.apple(identityToken: token, nonce: nonce), probe: probe)
        } catch {
            self.error = error.localizedDescription
            return nil
        }
    }

    // MARK: Browser sheet

    func signInWithGoogle(using session: WebAuthenticationSession) async -> AtticClient? {
        await self.signInInBrowser(.google, using: session)
    }

    /// Google everywhere, and Apple on the Mac: the server's page in the browser sheet hands
    /// back a code to trade for an account.
    func signInInBrowser(_ provider: SignInProvider, using session: WebAuthenticationSession) async -> AtticClient? {
        guard let probe, let base = ProviderSignIn.browserBase(for: probe) else { return nil }
        let verifier = ProviderSignIn.randomToken() + ProviderSignIn.randomToken()
        let url = BrowserSignIn.startURL(base: base, provider: provider, codeChallenge: ProviderSignIn.codeChallenge(for: verifier))
        do {
            switch try await ProviderSignIn.openBrowser(url, using: session) {
            case let .code(code):
                return await self.finishProvider(.browser(provider, code: code, verifier: verifier), probe: probe)
            case let .failed(message):
                self.error = message
            case .cancelled, .linked:
                break
            }
        } catch {
            self.error = error.localizedDescription
        }
        return nil
    }

    // MARK: Passkey

    /// Signs in with a passkey on the server's own page in the browser sheet. The passkey
    /// stands in for the two-factor code, so this never asks for one.
    func signInWithPasskey(using session: WebAuthenticationSession) async -> AtticClient? {
        guard let probe, let base = ProviderSignIn.browserBase(for: probe) else { return nil }
        let verifier = ProviderSignIn.randomToken() + ProviderSignIn.randomToken()
        let url = BrowserSignIn.passkeyURL(base: base, codeChallenge: ProviderSignIn.codeChallenge(for: verifier))
        do {
            switch try await ProviderSignIn.openBrowser(url, using: session) {
            case let .code(code):
                self.isWorking = true
                defer { self.isWorking = false }
                let client = try await AtticClient.exchangeCode(probe: probe, code: code, codeVerifier: verifier,
                                                                deviceName: DeviceName.current)
                self.cancelProvider()
                self.error = nil
                return client
            case let .failed(message):
                self.error = message
            case .cancelled, .linked:
                break
            }
        } catch {
            self.error = error.localizedDescription
        }
        return nil
    }

    // MARK: Finishing

    /// Trades a Google code or Apple token for an account; asks for the two-factor code
    /// when the account has one, then sends the same sign-in again with it.
    private func finishProvider(_ pending: PendingProvider, probe: ServerProbe) async -> AtticClient? {
        self.isWorking = true
        defer { self.isWorking = false }
        let code = self.pendingProvider == nil ? nil : self.twoFactorCode
        do {
            let client = switch pending {
            case let .apple(token, nonce):
                try await AtticClient.signInWithApple(probe: probe, identityToken: token, nonce: nonce,
                                                      totpCode: code, deviceName: DeviceName.current)
            case let .browser(_, authCode, verifier):
                try await AtticClient.exchangeCode(probe: probe, code: authCode, codeVerifier: verifier,
                                                   totpCode: code, deviceName: DeviceName.current)
            }
            self.cancelProvider()
            self.error = nil
            return client
        } catch let error as AtticClientError where error.code == .twoFactorRequired {
            self.pendingProvider = pending
            self.needsTwoFactor = true
            self.error = code == nil ? nil : error.localizedDescription
        } catch let error as AtticClientError where error.code == .identityNotLinked {
            self.cancelProvider()
            self.error = error.localizedDescription
        } catch {
            self.error = error.localizedDescription
        }
        return nil
    }
}
