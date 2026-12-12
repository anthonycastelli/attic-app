import AtticAPI
import AtticKit
import Foundation
import Observation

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

    var serverHost: String { self.probe?.url.host() ?? "" }

    var canSignIn: Bool {
        !self.isWorking && !self.password.isEmpty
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
        if let pin = probe.info.lanCertificatePin ?? probe.observedPin {
            return String(localized: "Certificate \(CertificateTrust.displayFingerprint(pin)) for \(self.serverHost) · this device will remember it")
        }
        return nil
    }

    func connect(to probe: ServerProbe) {
        self.probe = probe
        self.error = nil
    }

    /// Looks up a typed address or invite link.
    func connectToTypedAddress() async -> Bool {
        guard let url = ServerDiscovery.url(from: self.addressText) else {
            self.error = String(localized: "Enter an address like attic.example.com.")
            return false
        }
        if let invite = URL(string: self.addressText.trimmingCharacters(in: .whitespaces)).flatMap(InviteLink.init(url:)) {
            self.inviteCode = invite.code
        }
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
}
