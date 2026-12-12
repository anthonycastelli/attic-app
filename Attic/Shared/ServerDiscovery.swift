import AtticAPI
import AtticKit
import Foundation
import Observation

/// Looks for an Attic server on this network: the address Attic gives itself at home.
@Observable
final class ServerDiscovery {
    private(set) var found: [ServerProbe] = []
    private(set) var isSearching = false

    static let candidates = ["https://attic.local", "https://attic.local:8443"]

    func search() async {
        self.isSearching = true
        defer { self.isSearching = false }
        var found: [ServerProbe] = []
        for candidate in Self.candidates {
            guard let url = URL(string: candidate), let probe = try? await AtticClient.probe(url) else { continue }
            if !found.contains(where: { $0.info.serverID == probe.info.serverID }) {
                found.append(probe)
            }
        }
        self.found = found
    }

    /// Accepts "attic.example.com", "https://attic.example.com" or an invite link.
    static func url(from text: String) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let invite = URL(string: trimmed).flatMap(InviteLink.init(url:)) { return invite.server }
        let withScheme = trimmed.contains("://") ? trimmed : "https://\(trimmed)"
        guard let url = URL(string: withScheme), url.host() != nil else { return nil }
        return url
    }
}

