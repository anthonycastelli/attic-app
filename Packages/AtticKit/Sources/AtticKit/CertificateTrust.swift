import CryptoKit
import Foundation
import Security

/// Decides whether to trust a server's certificate.
///
/// Away from home the server sits behind Cloudflare or a real certificate, and the
/// system's own checks apply. At home Caddy signs `attic.local` with its own CA; the app
/// accepts that chain only when its root matches the pin it learned at sign-in.
public struct CertificateTrust: Sendable {
    public enum Policy: Sendable, Equatable {
        /// The system decides.
        case system
        /// Accept a chain whose root (or any certificate) hashes to this pin.
        case pinned(String)
        /// First contact with a home server: accept, and report the root's pin so the
        /// person can see it and the app can remember it.
        case trustOnFirstUse
    }

    public static func pin(of certificate: SecCertificate) -> String {
        let der = SecCertificateCopyData(certificate) as Data
        return SHA256.hash(data: der).map { String(format: "%02x", $0) }.joined()
    }

    public static func chain(of trust: SecTrust) -> [SecCertificate] {
        (SecTrustCopyCertificateChain(trust) as? [SecCertificate]) ?? []
    }

    /// The pin of the chain's last certificate: the root, or the highest one sent.
    public static func rootPin(of trust: SecTrust) -> String? {
        self.chain(of: trust).last.map(self.pin(of:))
    }

    public static func evaluate(_ trust: SecTrust, policy: Policy) -> Bool {
        switch policy {
        case .system:
            return SecTrustEvaluateWithError(trust, nil)
        case let .pinned(pin):
            if SecTrustEvaluateWithError(trust, nil) { return true }
            return self.chain(of: trust).contains { self.pin(of: $0) == pin }
        case .trustOnFirstUse:
            return true
        }
    }

    /// A short, readable form of a pin for the sign-in screen: `3F2A 91C0 …`.
    public static func displayFingerprint(_ pin: String) -> String {
        let upper = pin.uppercased().prefix(16)
        return stride(from: 0, to: upper.count, by: 4).map { start in
            let from = upper.index(upper.startIndex, offsetBy: start)
            let to = upper.index(from, offsetBy: 4, limitedBy: upper.endIndex) ?? upper.endIndex
            return String(upper[from..<to])
        }.joined(separator: " ")
    }
}

/// A URLSession delegate that applies a trust policy per host. It remembers the last root
/// pin it saw, for trust-on-first-use.
final class TrustDelegate: NSObject, URLSessionDelegate, URLSessionTaskDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var policies: [String: CertificateTrust.Policy] = [:]
    private var seen: [String: String] = [:]

    func setPolicy(_ policy: CertificateTrust.Policy, for host: String) {
        self.lock.withLock { self.policies[host.lowercased()] = policy }
    }

    func lastPin(for host: String) -> String? {
        self.lock.withLock { self.seen[host.lowercased()] }
    }

    func urlSession(
        _: URLSession,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping @Sendable (URLSession.AuthChallengeDisposition, URLCredential?) -> Void,
    ) {
        self.handle(challenge, completionHandler: completionHandler)
    }

    func urlSession(
        _: URLSession,
        task _: URLSessionTask,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping @Sendable (URLSession.AuthChallengeDisposition, URLCredential?) -> Void,
    ) {
        self.handle(challenge, completionHandler: completionHandler)
    }

    private func handle(
        _ challenge: URLAuthenticationChallenge,
        completionHandler: @escaping @Sendable (URLSession.AuthChallengeDisposition, URLCredential?) -> Void,
    ) {
        guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              let trust = challenge.protectionSpace.serverTrust
        else {
            completionHandler(.performDefaultHandling, nil)
            return
        }
        let host = challenge.protectionSpace.host.lowercased()
        let policy = self.lock.withLock {
            if let pin = CertificateTrust.rootPin(of: trust) { self.seen[host] = pin }
            return self.policies[host] ?? .system
        }
        if CertificateTrust.evaluate(trust, policy: policy) {
            completionHandler(.useCredential, URLCredential(trust: trust))
        } else {
            completionHandler(.cancelAuthenticationChallenge, nil)
        }
    }
}
