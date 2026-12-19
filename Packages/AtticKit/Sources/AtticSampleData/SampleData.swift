import AtticAPI
import AtticKit
import Foundation

/// The Smith family's Attic, as the mockups show it: for previews and tests.
public enum SampleData {
    public static let serverID = UUID(uuidString: "6C1F0E5B-2D4A-4C8E-9B1D-3A7F2E8C9D01")!
    public static let rootID = UUID(uuidString: "00000000-0000-4000-8000-000000000001")!
    public static let spaceID = UUID(uuidString: "00000000-0000-4000-8000-0000000000AA")!

    public static let user = UserDTO(
        id: UUID(uuidString: "00000000-0000-4000-8000-0000000000F1")!,
        username: "alex",
        displayName: "Alex Smith",
        email: nil,
        role: .owner,
        quotaBytes: 200_000_000_000,
        usedBytes: 121_400_000_000,
        canSharePublic: true,
        status: .active,
        rootItemID: rootID,
        lastSeenAt: nil,
    )

    public static let account = ServerAccount(
        serverID: serverID,
        serverName: "Smith Family Attic",
        lanURL: URL(string: "https://attic.local"),
        remoteURL: URL(string: "https://attic.smithfamily.net"),
        certificatePin: nil,
        deviceID: UUID(),
        user: user,
    )

    static let now = Date(timeIntervalSince1970: 1_797_000_000)

    public static func item(
        _ name: String,
        kind: ItemKind = .file,
        size: Int64 = 0,
        parent: UUID = rootID,
        modified: TimeInterval = 0,
        isShared: Bool = false,
        hasActiveLink: Bool = false,
    ) -> ItemDTO {
        ItemDTO(
            id: UUID(),
            parentID: parent,
            spaceID: spaceID,
            name: name,
            kind: kind,
            size: size,
            contentVersion: 1,
            metadataVersion: 1,
            contentHash: nil,
            createdAt: now.addingTimeInterval(modified - 86400),
            modifiedAt: now.addingTimeInterval(modified),
            capabilities: .all,
            isShared: isShared,
            hasActiveLink: hasActiveLink,
        )
    }

    /// The top of Alex's Attic in the Finder mockup.
    public static let rootChildren: [ItemDTO] = [
        item("Documents", kind: .folder, modified: -3600),
        item("Family Photos", kind: .folder, modified: -86400, isShared: true),
        item("Lake House 2026", kind: .folder, modified: -10_000_000, hasActiveLink: true),
        item("Taxes 2025.pdf", size: 2_400_000, modified: -21_000_000),
        item("Kitchen remodel.key", size: 48_100_000, modified: -600),
        item("Recipes.numbers", size: 1_100_000, modified: -1_000_000),
        item("Scans", kind: .folder, modified: -6_000_000),
    ]

    // MARK: For previews

    /// A client for the sample account that keeps its tokens apart from the real sign-in
    /// (its own keychain service and a temporary folder), so a preview can never sign the
    /// app out or in. It has no tokens: anything it asks the server for fails.
    public static let client = AtticClient(
        account: account,
        store: AccountStore(
            keychain: Keychain(service: "com.anthony.Attic.sample-data"),
            directory: FileManager.default.temporaryDirectory.appending(path: "AtticSampleData"),
        ),
    )

    public static let serverInfo = ServerInfo(
        serverID: serverID,
        name: "Smith Family Attic",
        version: "0.2.0",
        apiVersion: 1,
        lanURL: account.lanURL,
        remoteURL: account.remoteURL,
        publicLinksEnabled: true,
        mcpEnabled: false,
        lanCertificatePin: nil,
        signInProviders: [.apple, .google],
        passkeys: true,
    )

    public static let probe = ServerProbe(url: URL(string: "https://attic.local")!, info: serverInfo, isPubliclyTrusted: false)

    public static let riley = UserDTO(
        id: UUID(uuidString: "00000000-0000-4000-8000-0000000000F2")!,
        username: "riley",
        displayName: "Riley Smith",
        email: nil,
        role: .member,
        quotaBytes: 50_000_000_000,
        usedBytes: 47_500_000_000,
        canSharePublic: false,
        status: .active,
        rootItemID: UUID(),
        lastSeenAt: now.addingTimeInterval(-7200),
    )

    public static func link(
        to item: ItemDTO = rootChildren[2], isFileRequest: Bool = false, maxDownloads: Int? = nil,
    ) -> ShareLinkDTO {
        ShareLinkDTO(
            id: UUID(),
            token: "9FaN0DLI8Wv8FZPh4H1gvx",
            url: URL(string: "https://attic.smithfamily.net/s/9FaN0DLI")!,
            itemID: item.id,
            itemName: item.name,
            kind: .public,
            createdBy: "alex",
            createdAt: now.addingTimeInterval(-86400 * 3),
            expiresAt: now.addingTimeInterval(86400 * 27),
            hasPassword: false,
            requireSignIn: false,
            allowDownload: maxDownloads != 0,
            downloadCount: 2,
            revokedAt: nil,
            isHomeOnly: false,
            maxDownloads: maxDownloads,
            viewCount: 7,
            lastViewedAt: now.addingTimeInterval(-1800),
            lastViewedCountry: "US",
            isFileRequest: isFileRequest,
            uploadCount: isFileRequest ? 3 : nil,
        )
    }

    public static let comments: [CommentDTO] = [
        CommentDTO(
            id: UUID(), itemID: rootChildren[3].id, authorName: "Riley Smith", authorUsername: "riley",
            body: "@alex is this the final one?", createdAt: now.addingTimeInterval(-5400), canDelete: false,
        ),
        CommentDTO(
            id: UUID(), itemID: rootChildren[3].id, authorName: "Alex Smith", authorUsername: "alex",
            body: "Yes, filed it yesterday.", createdAt: now.addingTimeInterval(-600), canDelete: true,
        ),
    ]

    public static let notifications: [NotificationDTO] = [
        NotificationDTO(
            id: UUID(), kind: .mention, text: "Riley Smith mentioned you on Taxes 2025.pdf: @alex is this the final one?",
            itemID: rootChildren[3].id, itemName: "Taxes 2025.pdf", actorName: "Riley Smith", count: 1,
            createdAt: now.addingTimeInterval(-5400), readAt: nil, itemPath: "My Attic/Taxes 2025.pdf",
        ),
        NotificationDTO(
            id: UUID(), kind: .fileRequest, text: "Grandma June sent 2 files to Documents",
            itemID: rootChildren[0].id, itemName: "Documents", actorName: "Grandma June", count: 2,
            createdAt: now.addingTimeInterval(-9000), readAt: nil, itemPath: "My Attic/Documents",
        ),
        NotificationDTO(
            id: UUID(), kind: .added, text: "Riley Smith added 12 files to Family Photos",
            itemID: rootChildren[1].id, itemName: "Family Photos", actorName: "Riley Smith", count: 12,
            createdAt: now.addingTimeInterval(-86400), readAt: now.addingTimeInterval(-80000),
            itemPath: "My Attic/Family/Family Photos",
        ),
    ]
}
