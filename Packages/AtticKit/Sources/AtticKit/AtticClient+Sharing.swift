import AtticAPI
import Foundation

/// Share links, shared folders and the admin API.
public extension AtticClient {
    // MARK: Links

    /// The plain public link for Copy Attic Link: the same one each time.
    func copyLink(for id: UUID) async throws -> ShareLinkDTO {
        try await self.createLink(for: id, CreateShareLinkRequest(
            kind: .public, password: nil, expiresInDays: nil, requireSignIn: false, allowDownload: true,
        ))
    }

    func createLink(for id: UUID, _ request: CreateShareLinkRequest) async throws -> ShareLinkDTO {
        try await self.call("POST", Endpoint.itemLinks(id), body: request)
    }

    /// How long this person's new public links last, set from Settings on any of their devices.
    func linkPreferences() async throws -> LinkPreferencesDTO {
        try await self.get(LinkPreferencesDTO.self, Endpoint.myLinkPreferences)
    }

    /// `days` is one of `LinkPreferencesDTO.choices`; 0 means never.
    func setPublicLinkExpiry(days: Int) async throws -> LinkPreferencesDTO {
        try await self.call("PUT", Endpoint.myLinkPreferences, body: UpdateLinkPreferencesRequest(publicLinkExpiryDays: days))
    }

    func links(for id: UUID) async throws -> [ShareLinkDTO] {
        try await self.get([ShareLinkDTO].self, Endpoint.itemLinks(id))
    }

    func myLinks() async throws -> [ShareLinkDTO] {
        try await self.get([ShareLinkDTO].self, Endpoint.links)
    }

    func revokeLink(_ id: UUID) async throws {
        try await self.send("DELETE", Endpoint.link(id))
    }

    // MARK: Shared folders

    func sharing(of id: UUID) async throws -> SharingInfoDTO {
        try await self.get(SharingInfoDTO.self, Endpoint.itemSharing(id))
    }

    func share(_ id: UUID, with username: String, role: SpaceRole) async throws -> SharingInfoDTO {
        try await self.call("POST", Endpoint.shareFolder(id), body: ShareFolderRequest(username: username, role: role))
    }

    /// Everyone a folder can be shared with: the server's other accounts, by name.
    func people() async throws -> [PersonDTO] {
        try await self.get([PersonDTO].self, Endpoint.people)
    }

    func removeMember(_ userID: UUID, from spaceID: UUID) async throws {
        try await self.send("DELETE", Endpoint.spaceMember(spaceID, userID))
    }

    /// The web page for an item, for View on Attic.
    func webURL(for id: UUID) async -> URL? {
        await self.account.webURL?.appending(path: Endpoint.webItem(id))
    }

    // MARK: Admin

    func adminUsers() async throws -> [UserDTO] {
        try await self.get([UserDTO].self, Endpoint.adminUsers)
    }

    /// Sets someone's password for them, for when they've forgotten it.
    @discardableResult
    func adminSetPassword(of id: UUID, to password: String, signOutDevices: Bool) async throws -> UserDTO {
        try await self.call("POST", Endpoint.adminSetPassword(id),
                            body: AdminSetPasswordRequest(password: password, signOutDevices: signOutDevices))
    }

    func adminCreateUser(_ request: AdminCreateUserRequest) async throws -> AdminCreatedUser {
        try await self.call("POST", Endpoint.adminUsers, body: request)
    }

    /// A new one-time invite for someone, replacing the old one: for a lost invite, or to
    /// let someone choose a new password. The link is the web Join page.
    func adminResetInvite(of id: UUID) async throws -> AdminInvite {
        try await self.call("POST", Endpoint.adminResetInvite(id))
    }

    func adminUpdateUser(_ id: UUID, _ request: AdminUpdateUserRequest) async throws -> UserDTO {
        try await self.call("PATCH", Endpoint.adminUser(id), body: request)
    }

    func adminDeleteUser(_ id: UUID) async throws {
        try await self.send("DELETE", Endpoint.adminUser(id))
    }

    func adminStorage() async throws -> StorageReport {
        try await self.get(StorageReport.self, Endpoint.adminStorage)
    }

    func adminHealth() async throws -> HealthReport {
        try await self.get(HealthReport.self, Endpoint.adminHealth)
    }

    func adminLinks() async throws -> [ShareLinkDTO] {
        try await self.get([ShareLinkDTO].self, Endpoint.adminLinks)
    }
}

/// What `POST /admin/users/:id/invite` returns.
public struct AdminInvite: Codable, Sendable, Hashable {
    public var inviteCode: String
    /// The web Join page, `https://server/join/<code>`.
    public var inviteURL: URL

    public init(inviteCode: String, inviteURL: URL) {
        self.inviteCode = inviteCode
        self.inviteURL = inviteURL
    }
}
