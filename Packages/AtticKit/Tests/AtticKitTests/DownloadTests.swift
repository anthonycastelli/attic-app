@testable import AtticKit
import AtticAPI
import AtticSampleData
import Foundation
import Network
import Security
import Testing

/// The home address's certificate, signed the way Caddy does it: the server sends the leaf and
/// the intermediate, never the root, and replaces the intermediate every week.
struct HomeCertificateTests {
    static let root = Data(base64Encoded: "MIIBazCCARKgAwIBAgIUU2CMtCZEYlRqgF/31YNJ4amtoTAwCgYIKoZIzj0EAwIwFDESMBAGA1UEAwwJVGVzdCBSb290MB4XDTI2MTIyOTE4NTcxMloXDTM2MTIyNjE4NTcxMlowFDESMBAGA1UEAwwJVGVzdCBSb290MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEXIjaVetCujvPYRtbNdvmIl81cKE2By5VBsMvd4c1bpOqg1FCNnlmvGBIpx5LCZ0TNyuMaCL6IfFS1pJFxYKgraNCMEAwHQYDVR0OBBYEFGm7ECgyMkZYmvF/A8078sRV9fAzMA8GA1UdEwEB/wQFMAMBAf8wDgYDVR0PAQH/BAQDAgEGMAoGCCqGSM49BAMCA0cAMEQCIFxZ/QjMc6CJYbiYLaA1FkpiejEdmEkr/FoJd3NE+VG/AiBnqQzOuAUKu04aESy4gVXbzhMwKxFyQd5FcijJlIvFPw==")!
    /// Another server's root, with the same name.
    static let otherRoot = Data(base64Encoded: "MIIBbTCCARKgAwIBAgIUWFBr1Dr/JQgiDczMdjg1V5Y2DWcwCgYIKoZIzj0EAwIwFDESMBAGA1UEAwwJVGVzdCBSb290MB4XDTI2MTIyOTE4NTcxMloXDTM2MTIyNjE4NTcxMlowFDESMBAGA1UEAwwJVGVzdCBSb290MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEfz3f0WZ1HWxLZrBBLJqwmVuCXWDjqwMwGlpURwLUKTNZV5h71brfjEKLYDLREYLzn8+DAESDmH1brySiQdSM4KNCMEAwHQYDVR0OBBYEFLLFLkbWI+pDA8c5I+Fxhb3OeiaqMA8GA1UdEwEB/wQFMAMBAf8wDgYDVR0PAQH/BAQDAgEGMAoGCCqGSM49BAMCA0kAMEYCIQDtH2Swk2t0htzwclchjbc5p+OSgl5n3dHN+dG2xPgUCAIhAOAU/ANnNfJIs9HanRj4e7DCzRmLA56+CDm6RhmMrHpF")!
    static let firstWeek = ["MIIBgDCCASegAwIBAgIUVJsna6zp9sgBimWW8f2LIRrDQhIwCgYIKoZIzj0EAwIwHDEaMBgGA1UEAwwRVGVzdCBJbnRlcm1lZGlhdGUwHhcNMjYxMjI5MTg1NzEyWhcNMjcwMjI3MTg1NzEyWjAAMFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEHT+MaTBlVaAj3P/cWTOUqBN96R9hTQA1s0JffvvNqUJ1yxoR/rKkDwSqeTvLeAdSxattxNH+JAYo5niqVlEyOKNjMGEwGQYDVR0RAQH/BA8wDYILYXR0aWMubG9jYWwwEwYDVR0lBAwwCgYIKwYBBQUHAwEwDgYDVR0PAQH/BAQDAgeAMB8GA1UdIwQYMBaAFPSSNvdRIclHlGUk1CR8clscdncGMAoGCCqGSM49BAMCA0cAMEQCIA48j7f8d9GBfT4ZSxiSLpzi6qS9yMpRMMyKnuNLYySUAiBYuyLfknxFKupOU5k1p5RjpV0DjYQnpJWQL/NwM7mbMA==", "MIIBlzCCAT6gAwIBAgIUUeRt/hbZWtgto0vwtsdouay57VkwCgYIKoZIzj0EAwIwFDESMBAGA1UEAwwJVGVzdCBSb290MB4XDTI2MTIyOTE4NTcxMloXDTI3MDMyOTE4NTcxMlowHDEaMBgGA1UEAwwRVGVzdCBJbnRlcm1lZGlhdGUwWTATBgcqhkjOPQIBBggqhkjOPQMBBwNCAAQimrLDz3eW2DM+UKWlByKaa3+cUcEwHHNm3mW7HLx6LCNBQ7aFfyrktDjLVm/2AiAqkyiX7kDOEHIMWHktI3l2o2YwZDASBgNVHRMBAf8ECDAGAQH/AgEAMA4GA1UdDwEB/wQEAwIBBjAdBgNVHQ4EFgQU9JI291EhyUeUZSTUJHxyWxx2dwYwHwYDVR0jBBgwFoAUabsQKDIyRlia8X8DzTvyxFX18DMwCgYIKoZIzj0EAwIDRwAwRAIgeI68pRzAr4c0f4PbG5vkOwIZezV7g09FbDcagj8We/MCID3ywhxR5NXNJWTf0ooJ0pygXGNyZ31j978LOjgLld9s"]
    static let nextWeek = ["MIIBgTCCASegAwIBAgIUYOtZtmtgG/rtLAJ+hkXuiZStFegwCgYIKoZIzj0EAwIwHDEaMBgGA1UEAwwRVGVzdCBJbnRlcm1lZGlhdGUwHhcNMjYxMjI5MTg1NzEyWhcNMjcwMjI3MTg1NzEyWjAAMFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAE8O9+BjUAScYc4PQHqNgbq1GPL8M5F7BiuZW7PwBitcR+9QtfaTDo5aL8rUMvlCjUuJuBJpG11ZU8TE3szntM2KNjMGEwGQYDVR0RAQH/BA8wDYILYXR0aWMubG9jYWwwEwYDVR0lBAwwCgYIKwYBBQUHAwEwDgYDVR0PAQH/BAQDAgeAMB8GA1UdIwQYMBaAFMRiWXdBnQzhNp70X0c7Vb7aYQgxMAoGCCqGSM49BAMCA0gAMEUCIQC8bh6/QIvt+1qEletK8JbYGhpKCzH5KJtZVA41ujGedAIgfRo3UflwgK9VhNIwlQ3IVptVfBma6nTdnuWRWrBiGJE=", "MIIBmDCCAT6gAwIBAgIUHsswnj5PiwoEigL6D8VXraHlWeUwCgYIKoZIzj0EAwIwFDESMBAGA1UEAwwJVGVzdCBSb290MB4XDTI2MTIyOTE4NTcxMloXDTI3MDMyOTE4NTcxMlowHDEaMBgGA1UEAwwRVGVzdCBJbnRlcm1lZGlhdGUwWTATBgcqhkjOPQIBBggqhkjOPQMBBwNCAAQUu8RziMuFTPIMU9ekv52M75HRrLNBK4gucJjNJRVNiGA1rqWiaNvN8Yq8UjG8UTHxs69hs8qvPV+5bDV4hsgqo2YwZDASBgNVHRMBAf8ECDAGAQH/AgEAMA4GA1UdDwEB/wQEAwIBBjAdBgNVHQ4EFgQUxGJZd0GdDOE2nvRfRztVvtphCDEwHwYDVR0jBBgwFoAUabsQKDIyRlia8X8DzTvyxFX18DMwCgYIKoZIzj0EAwIDSAAwRQIgPJw+JkoQUAbL0pJW5fATXApLdvQEvfryxRVSOAX31DYCIQDb+GHB7PQIPYNvR3ens0+54tOZZiFBWEjFPxGdxhbArg=="]

    private func trust(_ chain: [String], host: String = "attic.local") throws -> SecTrust {
        let certificates = chain.compactMap { SecCertificateCreateWithData(nil, Data(base64Encoded: $0)! as CFData) }
        var trust: SecTrust?
        SecTrustCreateWithCertificates(certificates as CFArray, SecPolicyCreateSSL(true, host as CFString), &trust)
        let created = try #require(trust)
        // While the certificates above are valid.
        SecTrustSetVerifyDate(created, Date(timeIntervalSince1970: 1_798_660_000) as CFDate)
        return created
    }

    @Test func theRootOutlastsTheWeeklyIntermediate() throws {
        #expect(try CertificateTrust.evaluate(self.trust(Self.firstWeek), policy: .anchored(Self.root)))
        #expect(try CertificateTrust.evaluate(self.trust(Self.nextWeek), policy: .anchored(Self.root)))
        // What the app did before: the pin of the last certificate sent.
        let pin = try #require(try CertificateTrust.rootPin(of: self.trust(Self.firstWeek)))
        #expect(try CertificateTrust.evaluate(self.trust(Self.firstWeek), policy: .pinned(pin)))
        #expect(try !CertificateTrust.evaluate(self.trust(Self.nextWeek), policy: .pinned(pin)))
    }

    @Test func anotherRootOrHostIsRefused() throws {
        #expect(try !CertificateTrust.evaluate(self.trust(Self.firstWeek), policy: .anchored(Self.otherRoot)))
        #expect(try !CertificateTrust.evaluate(self.trust(Self.firstWeek, host: "evil.local"), policy: .anchored(Self.root)))
        #expect(try !CertificateTrust.evaluate(self.trust(Self.firstWeek), policy: .system))
        #expect(try !CertificateTrust.evaluate(self.trust(Self.firstWeek), policy: .anchored(Data("nonsense".utf8))))
    }

    @Test func theAccountTakesTheRootTheServerShares() {
        var account = SampleData.account
        account.certificatePin = "stale"
        #expect(account.homeTrust == .pinned("stale"))
        var info = ServerInfo(serverID: SampleData.serverID, name: "Attic", version: "0.2.9", apiVersion: 1, lanURL: nil, remoteURL: nil,
                              publicLinksEnabled: true, mcpEnabled: false, lanCertificatePin: nil, lanRootCertificate: Self.root)
        account.update(with: info)
        #expect(account.homeTrust == .anchored(Self.root))
        #expect(account.certificatePin == CertificateTrust.pin(ofDER: Self.root))
        // An older or odd answer doesn't lose it.
        info.lanRootCertificate = Data("nonsense".utf8)
        account.update(with: info)
        #expect(account.homeTrust == .anchored(Self.root))
    }
}

struct DownloadProgressTests {
    /// Serves one response over plain HTTP, a piece at a time.
    private func serve(status: String = "200 OK", pieces: Int, of size: Int) async throws -> (NWListener, URL) {
        let listener = try NWListener(using: .tcp, on: .any)
        let queue = DispatchQueue(label: "download-test")
        listener.newConnectionHandler = { connection in
            connection.start(queue: queue)
            connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { _, _, _, _ in
                let head = "HTTP/1.1 \(status)\r\nContent-Type: application/octet-stream\r\nContent-Length: \(pieces * size)\r\n\r\n"
                connection.send(content: Data(head.utf8), completion: .idempotent)
                for piece in 0..<pieces {
                    queue.asyncAfter(deadline: .now() + 0.1 * Double(piece + 1)) {
                        connection.send(content: Data(count: size), completion: .idempotent)
                    }
                }
            }
        }
        let port: NWEndpoint.Port = await withCheckedContinuation { continuation in
            listener.stateUpdateHandler = { state in
                if case .ready = state, let port = listener.port {
                    listener.stateUpdateHandler = nil
                    continuation.resume(returning: port)
                }
            }
            listener.start(queue: queue)
        }
        return (listener, URL(string: "http://127.0.0.1:\(port.rawValue)/file")!)
    }

    @Test func bytesShowWhileTheFileDownloads() async throws {
        let (listener, url) = try await self.serve(pieces: 10, of: 100_000)
        defer { listener.cancel() }
        let progress = Progress(totalUnitCount: 100)
        let sampler = Task {
            var seen: Set<Int64> = []
            while !Task.isCancelled {
                if progress.totalUnitCount == 1_000_000 { seen.insert(progress.completedUnitCount) }
                try? await Task.sleep(for: .milliseconds(20))
            }
            return seen
        }
        let (file, _) = try await URLSession.shared.download(for: URLRequest(url: url), delegate: DownloadProgress(progress))
        try? FileManager.default.removeItem(at: file)
        sampler.cancel()
        let partial = await sampler.value.filter { $0 > 0 && $0 < 1_000_000 }
        #expect(partial.count >= 3)
        #expect(progress.completedUnitCount == 1_000_000)
        #expect(progress.totalUnitCount == 1_000_000)
    }

    @Test func anErrorIsNotProgress() async throws {
        let (listener, url) = try await self.serve(status: "503 Service Unavailable", pieces: 1, of: 50)
        defer { listener.cancel() }
        let progress = Progress(totalUnitCount: 100)
        let (file, _) = try await URLSession.shared.download(for: URLRequest(url: url), delegate: DownloadProgress(progress))
        try? FileManager.default.removeItem(at: file)
        #expect(progress.completedUnitCount == 0)
        #expect(progress.totalUnitCount == 100)
    }
}
