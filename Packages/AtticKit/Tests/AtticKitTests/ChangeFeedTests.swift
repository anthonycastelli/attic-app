@testable import AtticKit
import AtticAPI
import Foundation
import Testing

struct ChangeFeedTests {
    /// A server whose log moves on when told to, and whose waits can go dead.
    private actor Server {
        var latest: Int64 = 5
        var dead = false
        private(set) var waits: [Int64] = []
        private(set) var news = 0

        func change() { self.latest += 1 }
        func die(_ dead: Bool) { self.dead = dead }
        func told() { self.news += 1 }

        func wait(since: Int64) async throws -> ChangesWaitResponse {
            self.waits.append(since)
            // A dead connection stays silent even after it would work again.
            if self.dead { try await Task.sleep(for: .seconds(60)) }
            while self.latest <= since { try await Task.sleep(for: .milliseconds(5)) }
            return ChangesWaitResponse(changed: true, anchor: self.latest)
        }
    }

    private func until(_ condition: () async -> Bool) async -> Bool {
        for _ in 0..<400 {
            if await condition() { return true }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return false
    }

    @Test func tellsAtTheStartAndAfterEachChange() async throws {
        let server = Server()
        let feed = ChangeFeed(pause: .milliseconds(10), currentAnchor: { await server.latest }, wait: { try await server.wait(since: $0) })
        let run = Task { await feed.run { await server.told() } }
        defer { run.cancel() }
        #expect(await self.until { await server.news == 1 })
        await server.change()
        #expect(await self.until { await server.news == 2 })
        await server.change()
        #expect(await self.until { await server.news == 3 })
        #expect(await self.until { await server.waits == [5, 6, 7] })
    }

    @Test func reconnectingFindsWhatADeadRequestMissed() async throws {
        let server = Server()
        await server.die(true)
        let feed = ChangeFeed(pause: .milliseconds(10), currentAnchor: { await server.latest }, wait: { try await server.wait(since: $0) })
        let run = Task { await feed.run { await server.told() } }
        defer { run.cancel() }
        #expect(await self.until { await server.waits.count == 1 })
        await server.die(false)
        await server.change()
        try await Task.sleep(for: .milliseconds(50))
        #expect(await server.news == 1)
        feed.reconnect()
        #expect(await self.until { await server.news == 2 })
        // It asked from where it was, so nothing in between is lost.
        #expect(await server.waits.prefix(2) == [5, 5])
    }

    @Test func stopsWhenCancelledOrSignedOut() async throws {
        let server = Server()
        let feed = ChangeFeed(pause: .milliseconds(10), currentAnchor: { await server.latest }, wait: { try await server.wait(since: $0) })
        let run = Task { await feed.run { await server.told() } }
        #expect(await self.until { await server.waits.count == 1 })
        run.cancel()
        await run.value

        let signedOut = ChangeFeed(pause: .milliseconds(10), currentAnchor: { throw AtticClientError.notSignedIn }, wait: { try await server.wait(since: $0) })
        await signedOut.run(onChanges: {}, onNeedsSignIn: { _ in await server.told() })
        #expect(await server.news == 2)
    }
}
