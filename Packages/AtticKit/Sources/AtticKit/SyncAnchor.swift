import Foundation

/// The change-feed position, as the bytes the File Provider stores as a sync anchor.
public struct SyncAnchor: Sendable, Hashable, Comparable {
    public var seq: Int64
    /// The server the anchor came from: an anchor from a server that was reset or
    /// replaced is never used against the new one.
    public var serverID: UUID

    public init(seq: Int64, serverID: UUID) {
        self.seq = seq
        self.serverID = serverID
    }

    public init?(data: Data) {
        guard let text = String(data: data, encoding: .utf8) else { return nil }
        let parts = text.split(separator: ":")
        guard parts.count == 2, let seq = Int64(parts[1]), let id = UUID(uuidString: String(parts[0])) else { return nil }
        self.seq = seq
        self.serverID = id
    }

    public var data: Data { Data("\(self.serverID.uuidString):\(self.seq)".utf8) }

    public static func < (lhs: SyncAnchor, rhs: SyncAnchor) -> Bool { lhs.seq < rhs.seq }
}

/// The opaque page token for listing a folder: the server's name cursor.
public enum PageCursor {
    public static func data(_ cursor: String) -> Data { Data(cursor.utf8) }

    public static func cursor(from data: Data) -> String? {
        let text = String(data: data, encoding: .utf8)
        return text?.isEmpty == false ? text : nil
    }
}
