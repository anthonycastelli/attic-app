import AtticAPI
import AtticKit
import FileProvider
import UniformTypeIdentifiers

typealias Identifiers = ItemIdentifiers

/// One server item as Finder and the Files app see it.
final class FileProviderItem: NSObject, NSFileProviderItem, NSFileProviderItemDecorating {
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

    /// Keep Downloaded or Remove Download from Finder's menu, if chosen for this item.
    /// Otherwise "Always keep downloaded" is set on the top folder and inherited by
    /// everything in it. iOS always downloads on demand.
    var contentPolicy: NSFileProviderContentPolicy {
        #if os(macOS)
            switch DownloadPolicy.choice(for: self.dto.id) {
            case .keep: return .downloadEagerlyAndKeepDownloaded
            case .onDemand: return .downloadLazily
            case nil: break
            }
            guard self.dto.parentID == nil || self.dto.id == self.identifiers.rootID else { return .inherited }
            return AppGroup.defaults.bool(forKey: "keepDownloaded") ? .downloadEagerlyAndKeepDownloaded : .downloadLazily
        #else
            .inherited
        #endif
    }

    /// Read by the Finder badges and the right-click menu's activation rules.
    var userInfo: [AnyHashable: Any]? {
        var info: [AnyHashable: Any] = [
            "isShared": self.dto.isShared,
            "hasLink": self.dto.hasActiveLink,
            "canShare": self.dto.capabilities.canShare,
            "isFolder": self.dto.kind == .folder,
        ]
        #if os(macOS)
            // Keep Downloaded and Remove Download: the Files app has no download policy.
            info["canKeepDownloaded"] = true
            info["keepsDownloaded"] = DownloadPolicy.choice(for: self.dto.id) == .keep
        #endif
        for action in FinderAction.allCases {
            info[action.userInfoKey] = action.isShown()
        }
        return info
    }

    /// The badges: a shared folder shows its people; an item with a link shows a link.
    var decorations: [NSFileProviderItemDecorationIdentifier]? {
        var decorations: [NSFileProviderItemDecorationIdentifier] = []
        if self.dto.isShared { decorations.append(Decoration.shared) }
        if self.dto.hasActiveLink { decorations.append(Decoration.link) }
        return decorations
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

/// Must match `NSFileProviderDecorations` in the extension's Info.plist.
enum Decoration {
    static let shared = NSFileProviderItemDecorationIdentifier("com.anthony.Attic.FileProvider.shared")
    static let link = NSFileProviderItemDecorationIdentifier("com.anthony.Attic.FileProvider.link")
}
