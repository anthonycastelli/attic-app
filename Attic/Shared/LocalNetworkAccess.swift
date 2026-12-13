import Darwin
import Foundation
import Network
import Observation
#if os(iOS)
    import UIKit
#endif

/// Asks for the Local Network permission while the person is setting Attic up, so the
/// question doesn't pop up later, out of context, when Finder or Files first syncs.
///
/// The File Provider and the right-click actions share the app's answer (TN3179), so one
/// question here covers all of them. Until it's answered, iOS silently blocks the File
/// Provider at home, because it runs in the background.
///
/// There's no API to ask or to read the answer (FB8711182). Attic asks by connecting to
/// the server's home address, and learns the answer from how that connection goes.
@Observable @MainActor
final class LocalNetworkAccess {
    enum State: Equatable {
        /// Not asked yet in this session.
        case unknown
        case asking
        case allowed
        case denied
        /// Not on the server's network right now, so the answer can't be read. The
        /// question was still asked.
        case notAtHome
    }

    private(set) var state: State = .unknown

    /// Asks, if macOS or iOS hasn't asked before, then waits on the answer. Keep it
    /// running while the screen is up: if the person changes the setting, the state
    /// follows. Cancelling the task stops it.
    func request(homeURL: URL?) async {
        // Works anywhere, even away from home, where the connection below can't ask.
        Self.triggerAlert()
        guard let homeURL, let host = homeURL.host(),
              let port = NWEndpoint.Port(rawValue: UInt16(homeURL.port ?? (homeURL.scheme == "http" ? 80 : 443)))
        else {
            self.state = .notAtHome
            return
        }
        self.state = .asking
        let connection = NWConnection(host: NWEndpoint.Host(host), port: port, using: .tcp)
        let updates = AsyncStream<NWConnection.State> { continuation in
            connection.stateUpdateHandler = { continuation.yield($0) }
            continuation.onTermination = { _ in connection.cancel() }
        }
        connection.start(queue: .global(qos: .userInitiated))
        for await update in updates {
            switch update {
            case .ready:
                self.state = .allowed
                connection.cancel()
                return
            case .waiting:
                // Waiting stays alive: allowing access later in Settings makes it ready.
                if case .localNetworkDenied? = connection.currentPath?.unsatisfiedReason {
                    self.state = .denied
                } else {
                    self.state = .notAtHome
                }
            case .failed:
                self.state = .notAtHome
                return
            case .cancelled:
                return
            default:
                break
            }
        }
    }

    /// Where the person turns it back on.
    static var settingsURL: URL? {
        #if os(macOS)
            URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocalNetwork")
        #else
            URL(string: UIApplication.openSettingsURLString)
        #endif
    }

    /// What the setup screens say about it.
    var summary: String {
        switch self.state {
        case .unknown: String(localized: "Not asked yet")
        case .asking: String(localized: "Waiting for your answer…")
        case .allowed: String(localized: "Allowed")
        case .denied: String(localized: "Not allowed. Turn on Attic in Settings › Privacy & Security › Local Network.")
        case .notAtHome: String(localized: "Asked. Attic checks again when you're home.")
        }
    }

    // MARK: Asking without a server

    /// Connects a UDP socket to made-up link-local addresses: the system asks, and no
    /// traffic is sent. From TN3179, "Trigger the local network alert". Best effort.
    nonisolated static func triggerAlert() {
        for var address in self.linkLocalAddresses() {
            let sock = socket(AF_INET6, SOCK_DGRAM, 0)
            guard sock >= 0 else { return }
            defer { close(sock) }
            withUnsafePointer(to: &address) { pointer in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                    _ = connect(sock, sa, socklen_t(MemoryLayout<sockaddr_in6>.size))
                }
            }
        }
    }

    /// Two random hosts on each broadcast-capable interface's link-local network, on the
    /// discard port.
    private nonisolated static func linkLocalAddresses() -> [sockaddr_in6] {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return [] }
        defer { freeifaddrs(first) }
        var addresses: [sockaddr_in6] = []
        for interface in sequence(first: first, next: { $0.pointee.ifa_next }) {
            guard interface.pointee.ifa_flags & UInt32(bitPattern: IFF_BROADCAST) != 0,
                  let sa = interface.pointee.ifa_addr,
                  sa.pointee.sa_family == AF_INET6,
                  Int(sa.pointee.sa_len) >= MemoryLayout<sockaddr_in6>.size
            else { continue }
            var address = UnsafeRawPointer(sa).load(as: sockaddr_in6.self)
            // Link-local: fe80::/10.
            let isLinkLocal = withUnsafeBytes(of: address.sin6_addr) { $0[0] == 0xFE && $0[1] & 0xC0 == 0x80 }
            guard isLinkLocal else { continue }
            address.sin6_port = UInt16(9).bigEndian
            for _ in 0 ..< 2 {
                var random = address
                withUnsafeMutableBytes(of: &random.sin6_addr) { bytes in
                    for index in 8 ..< 16 { bytes[index] = .random(in: 0 ... 255) }
                }
                addresses.append(random)
            }
        }
        return addresses
    }
}
