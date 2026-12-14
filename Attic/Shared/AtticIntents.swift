import AppIntents
import AtticAPI
import AtticKit
import Foundation
import UniformTypeIdentifiers

// Shortcuts and Siri: upload to Attic, get a file's link, and ask how much space is left.

/// A file or folder in Attic, for Shortcuts to pick and pass along.
struct AtticItemEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Attic Item"
    static let defaultQuery = AtticItemQuery()

    var id: UUID
    @Property(title: "Name") var name: String
    @Property(title: "Size") var size: Int
    @Property(title: "Modified") var modified: Date
    var isFolder: Bool

    init(_ item: ItemDTO) {
        self.id = item.id
        self.isFolder = item.kind == .folder
        self.name = item.name
        self.size = Int(item.size)
        self.modified = item.modifiedAt
    }

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(
            title: "\(self.name)",
            subtitle: self.isFolder ? "Folder" : "\(Int64(self.size).formattedFileSize)",
            image: .init(systemName: self.isFolder ? "folder" : "doc"),
        )
    }
}

/// Finds items by name with the server's search; suggests the recent ones.
struct AtticItemQuery: EntityStringQuery {
    func entities(for identifiers: [UUID]) async throws -> [AtticItemEntity] {
        let client = try AtticIntentClient.require()
        var found: [AtticItemEntity] = []
        for id in identifiers {
            if let item = try? await client.item(id) { found.append(AtticItemEntity(item)) }
        }
        return found
    }

    func entities(matching string: String) async throws -> [AtticItemEntity] {
        try await AtticIntentClient.require().search(string).prefix(30).map(AtticItemEntity.init)
    }

    func suggestedEntities() async throws -> [AtticItemEntity] {
        let client = try AtticIntentClient.require()
        if await client.account.supports(.stars), let recent = try? await client.recent() {
            return recent.prefix(20).map(AtticItemEntity.init)
        }
        return try await AtticIntentClient.topFolders(client)
    }
}

/// A folder in Attic, for where uploads go.
struct AtticFolderEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Attic Folder"
    static let defaultQuery = AtticFolderQuery()

    var id: UUID
    @Property(title: "Name") var name: String

    init(_ item: ItemDTO) {
        self.id = item.id
        self.name = item.parentID == nil ? String(localized: "My Attic") : item.name
    }

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(self.name)", image: .init(systemName: "folder"))
    }
}

struct AtticFolderQuery: EntityStringQuery {
    func entities(for identifiers: [UUID]) async throws -> [AtticFolderEntity] {
        let client = try AtticIntentClient.require()
        var found: [AtticFolderEntity] = []
        for id in identifiers {
            if let item = try? await client.item(id), item.kind == .folder { found.append(AtticFolderEntity(item)) }
        }
        return found
    }

    func entities(matching string: String) async throws -> [AtticFolderEntity] {
        try await AtticIntentClient.require().search(string)
            .filter { $0.kind == .folder }
            .prefix(30)
            .map(AtticFolderEntity.init)
    }

    func suggestedEntities() async throws -> [AtticFolderEntity] {
        let client = try AtticIntentClient.require()
        var folders: [AtticFolderEntity] = []
        if let root = await client.account.rootItemID, let item = try? await client.item(root) {
            folders.append(AtticFolderEntity(item))
        }
        if let root = await client.account.rootItemID {
            folders += try await client.children(of: root).items.filter { $0.kind == .folder }.map(AtticFolderEntity.init)
        }
        return folders
    }
}

enum AtticIntentError: Error, CustomLocalizedStringResourceConvertible {
    case notSignedIn
    case noRoom

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .notSignedIn: "Sign in to Attic first, in the Attic app."
        case .noRoom: "There isn't enough space on Attic for that."
        }
    }
}

/// The signed-in client, for intents that run without the app's window.
nonisolated enum AtticIntentClient {
    static func require() throws -> AtticClient {
        guard let client = AtticClient.restore() else { throw AtticIntentError.notSignedIn }
        return client
    }

    static func topFolders(_ client: AtticClient) async throws -> [AtticItemEntity] {
        guard let root = await client.account.rootItemID else { return [] }
        return try await client.children(of: root).items.map(AtticItemEntity.init)
    }
}

/// Sends files to Attic, into a folder or the top of Attic.
struct UploadToAtticIntent: AppIntent {
    static let title: LocalizedStringResource = "Upload to Attic"
    static let description = IntentDescription("Sends files to your Attic, into the folder you choose.")

    @Parameter(title: "Files", supportedContentTypes: [.item])
    var files: [IntentFile]

    @Parameter(title: "Folder", description: "Where the files go. The top of your Attic if you leave it empty.")
    var folder: AtticFolderEntity?

    static var parameterSummary: some ParameterSummary {
        Summary("Upload \(\.$files) to \(\.$folder)")
    }

    func perform() async throws -> some IntentResult & ReturnsValue<[AtticItemEntity]> & ProvidesDialog {
        let client = try AtticIntentClient.require()
        let parent: UUID
        if let folder {
            parent = folder.id
        } else if let root = await client.account.rootItemID {
            parent = root
        } else {
            throw AtticIntentError.notSignedIn
        }
        let staging = FileManager.default.temporaryDirectory.appending(path: "AtticShortcuts-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: staging) }

        var uploaded: [AtticItemEntity] = []
        for (index, file) in self.files.enumerated() {
            let name = file.filename.isEmpty ? String(localized: "Shortcut upload \(index + 1)") : file.filename
            let local = staging.appending(path: "\(index)-\(name)")
            if let url = file.fileURL, url.startAccessingSecurityScopedResource() {
                defer { url.stopAccessingSecurityScopedResource() }
                try FileManager.default.copyItem(at: url, to: local)
            } else {
                try file.data.write(to: local)
            }
            do {
                uploaded.append(try AtticItemEntity(await client.upload(local, parentID: parent, name: name)))
            } catch let error as AtticClientError where error.code == .quotaExceeded || error.code == .volumeFull {
                throw AtticIntentError.noRoom
            }
        }
        let place = self.folder?.name ?? String(localized: "My Attic")
        return .result(value: uploaded, dialog: "Uploaded ^[\(uploaded.count) file](inflect: true) to \(place).")
    }
}

/// A file or folder's link, the same one Copy Attic Link gives.
struct GetAtticLinkIntent: AppIntent {
    static let title: LocalizedStringResource = "Get Attic Link"
    static let description = IntentDescription("Gets the link to a file or folder in Attic, for anyone you send it to.")

    @Parameter(title: "Item")
    var item: AtticItemEntity

    static var parameterSummary: some ParameterSummary {
        Summary("Get the link to \(\.$item)")
    }

    func perform() async throws -> some IntentResult & ReturnsValue<URL> {
        let link = try await AtticIntentClient.require().copyLink(for: self.item.id)
        return .result(value: link.url)
    }
}

/// How much space is left, against the quota or the server's disk.
struct AtticSpaceLeftIntent: AppIntent {
    static let title: LocalizedStringResource = "Get Space Left in Attic"
    static let description = IntentDescription("Tells you how much space you've used in Attic and how much is left.")

    func perform() async throws -> some IntentResult & ReturnsValue<Int> & ProvidesDialog {
        let user = try await AtticIntentClient.require().me()
        guard let total = user.storageTotalBytes else {
            return .result(value: -1, dialog: "You've used \(user.usedBytes.formattedFileSize) in Attic.")
        }
        let left = max(0, total - user.usedBytes)
        return .result(
            value: Int(left),
            dialog: "\(left.formattedFileSize) left in Attic. You've used \(user.usedBytes.formattedFileSize) of \(total.formattedFileSize).",
        )
    }
}

struct AtticShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: UploadToAtticIntent(),
            phrases: ["Upload to \(.applicationName)", "Save to \(.applicationName)"],
            shortTitle: "Upload to Attic",
            systemImageName: "icloud.and.arrow.up",
        )
        AppShortcut(
            intent: GetAtticLinkIntent(),
            phrases: ["Get a link from \(.applicationName)", "Get an \(.applicationName) link"],
            shortTitle: "Get Link",
            systemImageName: "link",
        )
        AppShortcut(
            intent: AtticSpaceLeftIntent(),
            phrases: ["How much space is left in \(.applicationName)", "Check \(.applicationName) storage"],
            shortTitle: "Space Left",
            systemImageName: "externaldrive",
        )
    }
}
