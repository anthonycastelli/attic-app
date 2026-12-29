import AtticAPI
import Foundation

/// The server this device is signed in to, and who it's signed in as. Kept in the app
/// group so the File Provider extension reads the same account. The refresh token lives
/// in the Keychain, never here.
public struct ServerAccount: Codable, Sendable, Hashable {
    public var serverID: UUID
    public var serverName: String
    /// The address the app uses on the home network, such as `https://intersect.local:8443`.
    public var lanURL: URL?
    /// The home address for browsers, such as `http://intersect.local:8080`: plain HTTP,
    /// since browsers don't trust the certificate the app pins. Missing from accounts saved
    /// before servers reported it apart.
    public var homeWebURL: URL?
    /// The address away from home, such as `https://attic.smithfamily.net`.
    public var remoteURL: URL?
    /// SHA-256 of the home certificate's root, hex. Caddy's own CA signs the home address,
    /// which no device trusts by default, so the app pins it instead.
    public var certificatePin: String?
    /// The home certificate's root itself (DER), which the app trusts instead of the pin once
    /// the server has shared it. Missing with servers older than 0.2.9.
    public var rootCertificate: Data?
    public var deviceID: UUID
    public var user: UserDTO
    /// What the server offers beyond the basics, from its server info. Missing from
    /// accounts saved before the app read it, until the app next connects.
    public var features: [String]?
    /// The server's version and the newest release it knows of, from its server info, for
    /// the update notice admins get. Missing until the app next connects.
    public var serverVersion: String?
    public var latestServerRelease: ServerRelease?

    public init(
        serverID: UUID,
        serverName: String,
        lanURL: URL?,
        remoteURL: URL?,
        certificatePin: String?,
        deviceID: UUID,
        user: UserDTO,
        homeWebURL: URL? = nil,
        rootCertificate: Data? = nil,
    ) {
        self.serverID = serverID
        self.serverName = serverName
        self.lanURL = lanURL
        self.homeWebURL = homeWebURL
        self.remoteURL = remoteURL
        self.certificatePin = certificatePin
        self.rootCertificate = rootCertificate
        self.deviceID = deviceID
        self.user = user
    }

    /// How to check the home address's certificate.
    var homeTrust: CertificateTrust.Policy {
        self.rootCertificate.map { .anchored($0) } ?? self.certificatePin.map { .pinned($0) } ?? .system
    }

    public var rootItemID: UUID? { self.user.rootItemID }

    /// Whether the server offers a feature, as of the last time the app connected.
    public func supports(_ feature: ServerFeature) -> Bool {
        self.features?.contains(feature.rawValue) ?? false
    }

    /// The address to open in a browser: the public one when there is one, otherwise the
    /// home address browsers use.
    public var webURL: URL? { self.remoteURL ?? self.homeWebURL ?? self.lanURL }

    /// Takes in what the server reports about itself now: addresses and pin can change.
    public mutating func update(with info: ServerInfo) {
        self.serverName = info.name
        // The app keeps to HTTPS, which it pins; browsers get the plain-HTTP address.
        self.lanURL = info.lanSecureURL ?? info.lanURL ?? self.lanURL
        self.homeWebURL = info.lanURL ?? self.homeWebURL
        self.remoteURL = info.remoteURL
        if let pin = info.lanCertificatePin { self.certificatePin = pin }
        if let root = info.lanRootCertificate, let pin = CertificateTrust.pin(ofDER: root) {
            self.rootCertificate = root
            self.certificatePin = pin
        }
        self.features = info.features
        self.serverVersion = info.version
        self.latestServerRelease = info.latestRelease
    }

    /// The newer server release an admin can install, if there is one.
    public var serverUpdate: ServerRelease? {
        guard self.user.role.isAdmin, let latest = self.latestServerRelease, let version = self.serverVersion,
              ReleaseVersion.isNewer(latest.version, than: version) else { return nil }
        return latest
    }

    /// Server › Update in the web app, where an admin installs a new server release.
    public var serverUpdatePageURL: URL? {
        self.webURL?.appending(path: ServerRelease.updatePagePath)
    }
}

/// Reads and writes the account and its refresh token.
public struct AccountStore: Sendable {
    public let keychain: Keychain
    public let fileURL: URL

    public init(keychain: Keychain = Keychain(), directory: URL = AppGroup.containerURL) {
        self.keychain = keychain
        self.fileURL = directory.appending(path: "account.json")
    }

    static let refreshTokenKey = "refresh-token"

    public func load() -> ServerAccount? {
        guard let data = try? Data(contentsOf: self.fileURL) else { return nil }
        return try? AtticJSON.makeDecoder().decode(ServerAccount.self, from: data)
    }

    public func save(_ account: ServerAccount) throws {
        let data = try AtticJSON.makeEncoder().encode(account)
        try data.write(to: self.fileURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    public var refreshToken: String? { self.keychain.string(for: Self.refreshTokenKey) }

    /// The refresh token, or nil when this device has none. Throws when the Keychain
    /// can't be read right now, which is no reason to sign out.
    public func readRefreshToken() throws -> String? {
        try self.keychain.read(Self.refreshTokenKey)
    }

    /// Whether a refresh token may be saved: true unless the Keychain says there's none.
    var hasRefreshToken: Bool {
        do {
            return try self.readRefreshToken() != nil
        } catch {
            return true
        }
    }

    public func setRefreshToken(_ token: String) throws {
        try self.keychain.set(token, for: Self.refreshTokenKey)
    }

    public func signOut() {
        self.keychain.remove(Self.refreshTokenKey)
        try? FileManager.default.removeItem(at: self.fileURL)
    }
}
