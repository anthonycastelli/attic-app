import AtticKit
import FileProvider
import Foundation
#if os(macOS)
import AppKit
#endif

/// Adds Attic to Finder (Locations) or the Files app, and nudges it when the server
/// reports changes.
final class DomainManager: Sendable {
    var domain: NSFileProviderDomain {
        let domain = NSFileProviderDomain(
            identifier: NSFileProviderDomainIdentifier(AppGroup.domainIdentifier),
            // "Attic Debug" for Xcode's Debug builds on the Mac, so the two never look alike.
            displayName: Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "Attic",
        )
        // Finder's Trash holds what's deleted here; the server keeps its own copy in
        // Attic's trash for 30 days.
        domain.supportsSyncingTrash = false
        return domain
    }

    func isAdded() async -> Bool {
        let domains = (try? await NSFileProviderManager.domains()) ?? []
        return domains.contains { $0.identifier == self.domain.identifier }
    }

    func add() async throws {
        try await NSFileProviderManager.add(self.domain)
    }

    /// Takes Attic out of Finder or Files. On the Mac, files that hadn't uploaded yet are
    /// kept in a folder of their own, which Finder then shows, instead of being deleted.
    func removeAll() async {
        #if os(macOS)
            for domain in (try? await NSFileProviderManager.domains()) ?? [] {
                guard let kept = try? await NSFileProviderManager.remove(domain, mode: .preserveDirtyUserData) else { continue }
                NSWorkspace.shared.activateFileViewerSelecting([kept])
            }
        #endif
        try? await NSFileProviderManager.removeAllDomains()
    }

    /// Tells the extension to fetch changes now.
    func signalChanges() async {
        guard let manager = NSFileProviderManager(for: self.domain) else { return }
        try? await manager.signalEnumerator(for: .workingSet)
    }

    /// Tells the system the server answers again, so transfers that failed while it didn't
    /// start now rather than after the system's own, growing wait.
    func serverIsReachable() async {
        guard let manager = NSFileProviderManager(for: self.domain) else { return }
        try? await manager.signalErrorResolved(NSFileProviderError(.serverUnreachable))
        await self.signalChanges()
    }

    /// The folder Finder shows for Attic, for "Open Folder".
    func rootURL() async -> URL? {
        guard let manager = NSFileProviderManager(for: self.domain) else { return nil }
        return try? await manager.getUserVisibleURL(for: .rootContainer)
    }

    #if os(macOS)
    /// Shows the Attic folder in Finder. The URL is security-scoped: a sandboxed app has to
    /// start accessing it first, or Finder says the app has no permission to open it.
    func openRootFolder() async {
        guard let url = await self.rootURL() else { return }
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        NSWorkspace.shared.open(url)
    }
    #endif
}
