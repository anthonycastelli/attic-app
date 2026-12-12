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
}
