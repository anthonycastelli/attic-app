import FileProvider
import Foundation

/// Maps between server item IDs and the identifiers the File Provider uses: the person's
/// top folder is the root container; everything else is its UUID.
public struct ItemIdentifiers: Sendable {
    public let rootID: UUID

    public init(rootID: UUID) {
        self.rootID = rootID
    }

    public func identifier(for id: UUID) -> NSFileProviderItemIdentifier {
        id == self.rootID ? .rootContainer : NSFileProviderItemIdentifier(id.uuidString)
    }

    public func id(for identifier: NSFileProviderItemIdentifier) -> UUID? {
        switch identifier {
        case .rootContainer: self.rootID
        case .trashContainer, .workingSet: nil
        default: UUID(uuidString: identifier.rawValue)
        }
    }
}
