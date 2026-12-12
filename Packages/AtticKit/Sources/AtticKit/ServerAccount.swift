import AtticAPI
import Foundation

/// The server this device is signed in to, and who it's signed in as. Kept in the app
/// group so the File Provider extension reads the same account. The refresh token lives
/// in the Keychain, never here.
public struct ServerAccount: Codable, Sendable, Hashable {
    public var serverID: UUID
    public var serverName: String
    /// The address on the home network, such as `https://attic.local`.
    public var lanURL: URL?
    /// The address away from home, such as `https://attic.smithfamily.net`.
    public var remoteURL: URL?
    /// SHA-256 of the home certificate's root, hex. Caddy's own CA signs the home address,
    /// which no device trusts by default, so the app pins it instead.
    public var certificatePin: String?
    public var deviceID: UUID
    public var user: UserDTO

    public init(
        serverID: UUID,
        serverName: String,
        lanURL: URL?,
        remoteURL: URL?,
        certificatePin: String?,
        deviceID: UUID,
        user: UserDTO,
    ) {
        self.serverID = serverID
        self.serverName = serverName
        self.lanURL = lanURL
        self.remoteURL = remoteURL
        self.certificatePin = certificatePin
        self.deviceID = deviceID
        self.user = user
    }

    public var rootItemID: UUID? { self.user.rootItemID }

    /// The address to show for sharing and the web: the public one when there is one.
    public var webURL: URL? { self.remoteURL ?? self.lanURL }

    /// Takes in what the server reports about itself now: addresses and pin can change.
    public mutating func update(with info: ServerInfo) {
        self.serverName = info.name
        self.lanURL = info.lanURL ?? self.lanURL
        self.remoteURL = info.remoteURL
        if let pin = info.lanCertificatePin { self.certificatePin = pin }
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

    public func setRefreshToken(_ token: String) throws {
        try self.keychain.set(token, for: Self.refreshTokenKey)
    }

    public func signOut() {
        self.keychain.remove(Self.refreshTokenKey)
        try? FileManager.default.removeItem(at: self.fileURL)
    }
}
