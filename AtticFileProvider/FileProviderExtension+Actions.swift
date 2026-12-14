import AtticAPI
import AtticKit
import FileProvider
import UserNotifications
#if os(macOS)
    import AppKit
#else
    import UIKit
#endif

/// Right-click actions that run here, with no window: Finder and Files show nothing while
/// they work. The rest, which need a sheet, are in the AtticFileProviderUI extension.
extension FileProviderExtension: NSFileProviderCustomAction {
    func performAction(
        identifier actionIdentifier: NSFileProviderExtensionActionIdentifier,
        onItemsWithIdentifiers itemIdentifiers: [NSFileProviderItemIdentifier],
        completionHandler: @escaping ((any Error)?) -> Void,
    ) -> Progress {
        nonisolated(unsafe) let completionHandler = completionHandler
        return self.perform {
            do {
                let client = try self.requireClient()
                guard FinderAction(rawValue: actionIdentifier.rawValue) == .copyLink else {
                    throw CocoaError(.featureUnsupported)
                }
                let ids = itemIdentifiers.compactMap { self.identifiers.id(for: $0) }
                guard !ids.isEmpty, ids.count == itemIdentifiers.count else { throw NSFileProviderError(.noSuchItem) }
                try await self.copyLinks(for: ids, client: client)
                completionHandler(nil)
            } catch {
                completionHandler(ProviderError.map(error))
            }
        }
    }

    /// Copy Attic Link: the links go on the clipboard and a notification says so, showing them.
    private func copyLinks(for ids: [UUID], client: AtticClient) async throws {
        // One at a time: a selection is a handful of items, and order matters.
        var links: [ShareLinkDTO] = []
        for id in ids { try await links.append(client.copyLink(for: id)) }
        let text = links.map(\.url.absoluteString).joined(separator: "\n")
        await MainActor.run {
            #if os(macOS)
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
            #else
                UIPasteboard.general.string = text
            #endif
        }
        for link in links { ActivityLog.record(.linkCopied, name: link.itemName) }
        await Self.notifyCopied(links)
    }

    private static func notifyCopied(_ links: [ShareLinkDTO]) async {
        let content = UNMutableNotificationContent()
        content.title = links.count == 1
            ? String(localized: "Link copied")
            : String(localized: "\(links.count) links copied")
        if links.contains(where: \.isHomeOnly) {
            content.subtitle = String(localized: "Works only on your home network until remote access is set up.")
        }
        content.body = links.map(\.url.absoluteString).joined(separator: "\n")
        // One at a time in Notification Center: a new copy replaces the last.
        let request = UNNotificationRequest(identifier: "com.anthony.Attic.linkCopied", content: content, trigger: nil)
        try? await UNUserNotificationCenter.current().add(request)
    }
}
