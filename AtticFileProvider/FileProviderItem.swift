import AtticAPI
import AtticKit
import FileProvider
import UniformTypeIdentifiers

/// Maps between server item IDs and the identifiers the File Provider uses: the person's
/// top folder is the root container; everything else is its UUID.
struct Identifiers: Sendable {
    let rootID: UUID

    func identifier(for id: UUID) -> NSFileProviderItemIdentifier {
        id == self.rootID ? .rootContainer : NSFileProviderItemIdentifier(id.uuidString)
    }

    func id(for identifier: NSFileProviderItemIdentifier) -> UUID? {
        switch identifier {
        case .rootContainer: self.rootID
        case .trashContainer, .workingSet: nil
        default: UUID(uuidString: identifier.rawValue)
        }
    }
}

/// One server item as Finder and the Files app see it.
final class FileProviderItem: NSObject, NSFileProviderItem {
    let dto: ItemDTO
    let identifiers: Identifiers

    init(_ dto: ItemDTO, identifiers: Identifiers) {
        self.dto = dto
        self.identifiers = identifiers
    }

    var itemIdentifier: NSFileProviderItemIdentifier { self.identifiers.identifier(for: self.dto.id) }

    var parentItemIdentifier: NSFileProviderItemIdentifier {
        guard let parent = self.dto.parentID else { return .rootContainer }
        return self.identifiers.identifier(for: parent)
    }

    var filename: String { self.dto.parentID == nil ? "Attic" : self.dto.name }

    var contentType: UTType {
        switch self.dto.kind {
        case .folder: .folder
        case .symlink: .symbolicLink
        case .file: UTType(filenameExtension: (self.dto.name as NSString).pathExtension) ?? .data
        }
    }

    var documentSize: NSNumber? { self.dto.kind == .file ? NSNumber(value: self.dto.size) : nil }
    var creationDate: Date? { self.dto.createdAt }
    var contentModificationDate: Date? { self.dto.modifiedAt }

    var capabilities: NSFileProviderItemCapabilities {
        var capabilities: NSFileProviderItemCapabilities = [.allowsReading]
        if self.dto.kind == .folder { capabilities.insert(.allowsContentEnumerating) }
        let can = self.dto.capabilities
        if can.canWrite {
            capabilities.insert(self.dto.kind == .folder ? .allowsAddingSubItems : .allowsWriting)
        }
        if can.canRename { capabilities.formUnion([.allowsRenaming, .allowsReparenting]) }
        if can.canDelete { capabilities.formUnion([.allowsTrashing, .allowsDeleting]) }
        return capabilities
    }

    var itemVersion: NSFileProviderItemVersion {
        NSFileProviderItemVersion(
            contentVersion: ItemVersion.data(self.dto.contentVersion),
            metadataVersion: ItemVersion.data(self.dto.metadataVersion),
        )
    }

    /// "Always keep downloaded" is set on the top folder and inherited by everything in it.
    /// iOS always downloads on demand.
    var contentPolicy: NSFileProviderContentPolicy {
        #if os(macOS)
            guard self.dto.parentID == nil || self.dto.id == self.identifiers.rootID else { return .inherited }
            return AppGroup.defaults.bool(forKey: "keepDownloaded") ? .downloadEagerlyAndKeepDownloaded : .downloadLazily
        #else
            .inherited
        #endif
    }

    /// Read by the Finder badges and the right-click menu.
    var userInfo: [AnyHashable: Any]? {
        ["isShared": self.dto.isShared, "hasLink": self.dto.hasActiveLink, "spaceID": self.dto.spaceID.uuidString]
    }
}

/// The server's version counters as the bytes the File Provider compares.
enum ItemVersion {
    static func data(_ value: Int64) -> Data {
        withUnsafeBytes(of: value.bigEndian) { Data($0) }
    }

    static func value(_ data: Data) -> Int64? {
        guard data.count == 8 else { return nil }
        return data.withUnsafeBytes { Int64(bigEndian: $0.loadUnaligned(as: Int64.self)) }
    }
}
