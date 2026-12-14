import AtticAPI
import Foundation

/// Stars, Recent, comments, notifications and file requests.
public extension AtticClient {
    @discardableResult
    func setStarred(_ id: UUID, _ starred: Bool) async throws -> ItemDTO {
        try await self.call(starred ? "PUT" : "DELETE", Endpoint.star(id))
    }

    func starred() async throws -> [ItemDTO] {
        try await self.get([ItemDTO].self, Endpoint.starred)
    }

    /// Files changed most recently anywhere this person can see.
    func recent() async throws -> [ItemDTO] {
        try await self.get([ItemDTO].self, Endpoint.recent)
    }

    func comments(on id: UUID) async throws -> [CommentDTO] {
        try await self.get([CommentDTO].self, Endpoint.comments(id))
    }

    @discardableResult
    func addComment(_ body: String, on id: UUID) async throws -> CommentDTO {
        try await self.call("POST", Endpoint.comments(id), body: CreateCommentRequest(body: body))
    }

    func deleteComment(_ id: UUID) async throws {
        try await self.send("DELETE", Endpoint.comment(id))
    }

    func notifications() async throws -> NotificationsPage {
        try await self.get(NotificationsPage.self, Endpoint.notifications)
    }

    /// Marks these read, or all of them when `ids` is `nil`.
    @discardableResult
    func markNotificationsRead(_ ids: [UUID]? = nil) async throws -> NotificationsPage {
        try await self.call("POST", Endpoint.readNotifications, body: ReadNotificationsRequest(ids: ids))
    }

    /// A link anyone can use to send files into a folder, without seeing what's in it.
    func requestFiles(into folderID: UUID, forDays days: Int) async throws -> ShareLinkDTO {
        try await self.createLink(for: folderID, CreateShareLinkRequest(
            kind: .public, expiresInDays: days, requireSignIn: false, allowDownload: false, isFileRequest: true,
        ))
    }
}
