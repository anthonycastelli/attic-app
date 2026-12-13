import AtticAPI
import AtticKit
import dnssd
import Foundation
import Network
import Observation

/// Looks for Attic servers on this network. Each server announces itself over Bonjour as
/// `_attic._tcp`, pointing at its own `.local` name, so it's found whatever it's called;
/// attic.local, the name older servers asked people to set up, is tried too.
@Observable
final class ServerDiscovery {
    private(set) var found: [ServerProbe] = []
    private(set) var isSearching = false

    static let serviceType = "_attic._tcp"
    static let candidates = ["https://attic.local", "https://attic.local:8443"]

    /// Keeps looking until the calling task is cancelled, adding servers as they answer.
    /// `isSearching` turns off once the first few seconds have passed and the fixed
    /// addresses have answered or not.
    func search() async {
        self.isSearching = true
        let start = ContinuousClock.now
        async let browsing: Void = self.browse()
        await withTaskGroup(of: ServerProbe?.self) { group in
            for candidate in Self.candidates {
                guard let url = URL(string: candidate) else { continue }
                group.addTask { try? await AtticClient.probe(url) }
            }
            for await probe in group {
                if let probe { self.add(probe) }
            }
        }
        try? await Task.sleep(until: start + .seconds(4))
        self.isSearching = false
        await browsing
    }

    private func add(_ probe: ServerProbe) {
        guard !self.found.contains(where: { $0.info.serverID == probe.info.serverID }) else { return }
        // By name, like Finder's Network list, so the order is the same on every launch
        // whichever server answers first.
        let index = self.found.firstIndex {
            probe.info.name.localizedStandardCompare($0.info.name) == .orderedAscending
        } ?? self.found.endIndex
        self.found.insert(probe, at: index)
    }

    private func browse() async {
        let browser = NWBrowser(for: .bonjourWithTXTRecord(type: Self.serviceType, domain: "local."), using: .tcp)
        let results = AsyncStream<NWBrowser.Result> { continuation in
            browser.browseResultsChangedHandler = { _, changes in
                for change in changes {
                    if case let .added(result) = change { continuation.yield(result) }
                }
            }
            browser.stateUpdateHandler = { state in
                if case .failed = state { continuation.finish() }
            }
            continuation.onTermination = { _ in browser.cancel() }
            browser.start(queue: .main)
        }
        await withDiscardingTaskGroup { group in
            for await result in results {
                group.addTask { await self.consider(result) }
            }
        }
    }

    /// Resolves an announcement to an address and asks the server there who it is.
    private func consider(_ result: NWBrowser.Result) async {
        guard case let .service(name, type, domain, interface) = result.endpoint else { return }
        var txt: [String: String] = [:]
        if case let .bonjour(record) = result.metadata { txt = record.dictionary }
        if let id = txt["id"].flatMap(UUID.init(uuidString:)), self.found.contains(where: { $0.info.serverID == id }) { return }

        var urls: [URL] = []
        // The server's own name and HTTPS port first: that's what its certificate covers.
        if let target = await Self.resolve(name: name, type: type, domain: domain, interfaceIndex: interface?.index ?? 0) {
            urls.append(Self.url(host: target.host, port: target.port))
        }
        // Then the home address its owner chose, which on a dev server is plain HTTP.
        if let url = txt["url"].flatMap(URL.init(string:)), !urls.contains(url) { urls.append(url) }
        for url in urls {
            if let probe = try? await AtticClient.probe(url) {
                self.add(probe)
                return
            }
        }
    }

    static func url(host: String, port: UInt16) -> URL {
        let host = host.hasSuffix(".") ? String(host.dropLast()) : host
        return URL(string: port == 443 ? "https://\(host)" : "https://\(host):\(port)")!
    }

    /// The host and port a service's SRV record names, which NWBrowser doesn't give.
    nonisolated static func resolve(name: String, type: String, domain: String, interfaceIndex: Int) async -> (host: String, port: UInt16)? {
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async {
                Resolution(continuation).start(name: name, type: type, domain: domain, interfaceIndex: interfaceIndex)
            }
        }
    }

    /// Accepts "attic.example.com", "https://attic.example.com" or an invite link.
    static func url(from text: String) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let invite = self.invite(from: trimmed) { return invite.server }
        let withScheme = trimmed.contains("://") ? trimmed : "https://\(trimmed)"
        guard let url = Self.lowercasingScheme(URL(string: withScheme)), url.host() != nil else { return nil }
        return url
    }

    /// An invite in either form: `https://server/join/CODE` (the web page an admin sends)
    /// or `attic://join?server=…&code=…` (the QR code). Typed or pasted text can arrive as
    /// "Http://…" from autocapitalization, which `InviteLink` would miss.
    static func invite(from text: String) -> InviteLink? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return Self.lowercasingScheme(URL(string: trimmed)).flatMap(InviteLink.init(url:))
    }

    private static func lowercasingScheme(_ url: URL?) -> URL? {
        guard let url, var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
        components.scheme = components.scheme?.lowercased()
        return components.url ?? url
    }
}

/// One DNSServiceResolve call, answered once: by the first result, an error or a timeout.
/// Everything happens on the main queue.
private nonisolated final class Resolution: @unchecked Sendable {
    typealias Target = (host: String, port: UInt16)
    private var continuation: CheckedContinuation<Target?, Never>?
    private var ref: DNSServiceRef?

    init(_ continuation: CheckedContinuation<Target?, Never>) {
        self.continuation = continuation
    }

    func start(name: String, type: String, domain: String, interfaceIndex: Int) {
        // Kept alive by the callback's context until `finish` lets go.
        let context = Unmanaged.passRetained(self).toOpaque()
        var ref: DNSServiceRef?
        let error = DNSServiceResolve(&ref, 0, UInt32(interfaceIndex), name, type, domain, { _, _, _, error, _, host, port, _, _, context in
            guard let context else { return }
            let resolution = Unmanaged<Resolution>.fromOpaque(context).takeUnretainedValue()
            guard error == kDNSServiceErr_NoError, let host else { return resolution.finish(nil) }
            resolution.finish((String(cString: host), UInt16(bigEndian: port)))
        }, context)
        guard error == kDNSServiceErr_NoError, let ref else {
            self.ref = nil
            return self.finish(nil)
        }
        self.ref = ref
        DNSServiceSetDispatchQueue(ref, .main)
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { self.finish(nil) }
    }

    private func finish(_ target: Target?) {
        guard let continuation else { return }
        self.continuation = nil
        if let ref { DNSServiceRefDeallocate(ref) }
        self.ref = nil
        continuation.resume(returning: target)
        Unmanaged.passUnretained(self).release()
    }
}
