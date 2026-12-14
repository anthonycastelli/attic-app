import AtticAPI
import AtticKit
import FileProvider
import FileProviderUI
import SwiftUI
#if os(macOS)
    import AppKit
#else
    import UIKit
#endif

/// Runs Attic's right-click actions in Finder and the Files app. Copy Attic Link and View on
/// Attic finish at once (in Files, a home-only link says so first); the others show a small sheet.
final class ActionViewController: FPUIActionExtensionViewController {
    private var client: AtticClient?
    private var identifiers = ItemIdentifiers(rootID: UUID())

    override func prepare(forAction actionIdentifier: String, itemIdentifiers: [NSFileProviderItemIdentifier]) {
        guard let client = AtticClient.restore(), let account = client.store.load(), let root = account.rootItemID else {
            self.show(ActionMessage(title: "Attic is signed out", message: String(localized: "Open Attic to sign in again.")) { [weak self] in self?.finish() })
            return
        }
        self.client = client
        self.identifiers = ItemIdentifiers(rootID: root)
        guard let action = FinderAction(rawValue: actionIdentifier) else {
            FinderItemResolver.log.error("Unknown action \(actionIdentifier, privacy: .public)")
            self.cancel(CocoaError(.featureUnsupported))
            return
        }
        self.show(ActionProgress(title: action.title))
        // Finder on the Mac passes its own identifiers, not Attic's: they're looked up first.
        let resolver = FinderItemResolver(
            identifiers: self.identifiers,
            client: client,
            domainIdentifier: self.extensionContext.domainIdentifier ?? NSFileProviderDomainIdentifier(AppGroup.domainIdentifier),
        )
        let done: () -> Void = { [weak self] in self?.finish() }
        Task {
            let ids = await resolver.resolve(itemIdentifiers)
            guard !ids.isEmpty, ids.count == itemIdentifiers.count else {
                self.show(ActionMessage(
                    title: "Attic couldn't find this item",
                    message: String(localized: "It may not have finished syncing. Try again in a moment."),
                    onDone: done,
                ))
                return
            }
            self.perform(action, on: ids, client: client)
        }
    }

    private func perform(_ action: FinderAction, on ids: [UUID], client: AtticClient) {
        let id = ids[0]
        switch action {
        case .copyLink:
            // Made out here: inside the Task, which holds self, a weak capture means nothing.
            let done: () -> Void = { [weak self] in self?.finish() }
            Task {
                do {
                    // One at a time: a selection is a handful of items, and order matters.
                    var links: [ShareLinkDTO] = []
                    for id in ids { try await links.append(client.copyLink(for: id)) }
                    Pasteboard.copy(links.map(\.url.absoluteString).joined(separator: "\n"))
                    for link in links { ActivityLog.record(.linkCopied, name: link.itemName) }
                    #if os(macOS)
                        // On the Mac the copy is the whole action: no sheet to dismiss.
                        self.finish()
                    #else
                    if links.contains(where: \.isHomeOnly) {
                        self.show(ActionMessage(
                            title: "Link copied",
                            message: String(localized: "This link works only on your home network until remote access is set up."),
                            onDone: done,
                        ))
                    } else {
                        self.finish()
                    }
                    #endif
                } catch {
                    self.showError(error)
                }
            }
        case .viewOnAttic:
            Task {
                if let url = await client.webURL(for: id) { Pasteboard.open(url, from: self) }
                self.finish()
            }
        case .privateLink:
            self.show(PrivateLinkView(client: client, itemID: id) { [weak self] in self?.finish() })
        case .shareWith:
            self.show(ShareWithView(client: client, itemID: id) { [weak self] in self?.finish() })
        case .fileInfo:
            self.show(FileInfoView(client: client, itemID: id) { [weak self] in self?.finish() })
        case .versionHistory:
            self.show(VersionHistoryView(client: client, itemID: id) { [weak self] in self?.finish() })
        case .keepDownloaded, .removeDownload:
            #if os(macOS)
                let domainIdentifier = self.extensionContext.domainIdentifier ?? NSFileProviderDomainIdentifier(AppGroup.domainIdentifier)
                guard let downloads = DownloadActions(identifiers: self.identifiers, domainIdentifier: domainIdentifier) else {
                    self.cancel(CocoaError(.featureUnsupported))
                    return
                }
                Task {
                    do {
                        if action == .keepDownloaded { try await downloads.keep(ids) } else { try await downloads.remove(ids) }
                        self.finish()
                    } catch {
                        self.showError(error)
                    }
                }
            #else
                self.cancel(CocoaError(.featureUnsupported))
            #endif
        }
    }

    override func prepare(forError error: any Error) {
        self.show(ActionMessage(title: "Attic", message: error.localizedDescription) { [weak self] in self?.finish() })
    }

    private func showError(_ error: any Error) {
        self.show(ActionMessage(title: "Something went wrong", message: error.localizedDescription) { [weak self] in self?.finish() })
    }

    private func finish() {
        self.extensionContext.completeRequest()
    }

    private func cancel(_ error: any Error) {
        self.extensionContext.cancelRequest(withError: error)
    }

    private func show(_ view: some View) {
        for child in self.children {
            child.view.removeFromSuperview()
            child.removeFromParent()
        }
        #if os(macOS)
            let host = NSHostingController(rootView: AnyView(view.frame(minWidth: 380).padding(20)))
        #else
            let host = UIHostingController(rootView: AnyView(view.padding(20)))
        #endif
        self.addChild(host)
        host.view.translatesAutoresizingMaskIntoConstraints = false
        self.view.addSubview(host.view)
        NSLayoutConstraint.activate([
            host.view.leadingAnchor.constraint(equalTo: self.view.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: self.view.trailingAnchor),
            host.view.topAnchor.constraint(equalTo: self.view.topAnchor),
            host.view.bottomAnchor.constraint(equalTo: self.view.bottomAnchor),
        ])
        #if os(macOS)
            self.preferredContentSize = host.view.fittingSize
        #endif
    }
}

/// The clipboard and the browser, on either platform.
enum Pasteboard {
    static func copy(_ text: String) {
        #if os(macOS)
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
        #else
            UIPasteboard.general.string = text
        #endif
    }

    @MainActor
    static func open(_ url: URL, from controller: FPUIActionExtensionViewController) {
        #if os(macOS)
            NSWorkspace.shared.open(url)
        #else
            controller.extensionContext.open(url) { _ in }
        #endif
    }
}
