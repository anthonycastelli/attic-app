import AtticAPI
import Foundation

/// The item index for Spotlight, and where the space went.
public extension AtticClient {
    /// A page of every item this person can see, in ID order. Pass the last page's
    /// `nextCursor` for the next. Servers without the index answer 404.
    func index(cursor: String? = nil, limit: Int = 500) async throws -> ChildrenPage {
        var query = [URLQueryItem(name: "limit", value: String(limit))]
        if let cursor { query.append(URLQueryItem(name: "cursor", value: cursor)) }
        return try await self.get(ChildrenPage.self, Endpoint.itemIndex, query: query)
    }

    /// What takes up this person's space: kinds of files, the largest, duplicates, old
    /// videos, earlier versions and the trash.
    func spaceReport() async throws -> SpaceReport {
        try await self.get(SpaceReport.self, Endpoint.myStorage, timeout: 60)
    }
}
