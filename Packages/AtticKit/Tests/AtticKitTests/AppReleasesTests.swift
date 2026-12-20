import AtticAPI
import AtticSampleData
@testable import AtticKit
import Foundation
import Testing

struct AppReleasesTests {
    @Test func decodesGitHubsLatestRelease() throws {
        let json = #"""
        {"tag_name":"v0.2.5","html_url":"https://github.com/anthonycastelli/attic-app/releases/tag/v0.2.5",
         "published_at":"2026-12-18T10:00:00Z","body":"### Added\n- Things",
         "assets":[{"name":"Attic-iOS.ipa","browser_download_url":"https://example.com/a.ipa","size":10},
                   {"name":"Attic-0.2.5.dmg","browser_download_url":"https://example.com/a.dmg","size":20}]}
        """#
        let release = try AppReleases.decode(Data(json.utf8))
        #expect(release.version == "0.2.5")
        #expect(release.macDownload?.name == "Attic-0.2.5.dmg")
        #expect(release.isNewer(than: "0.2.4"))
        #expect(!release.isNewer(than: "0.2.5"))
    }

    @Test func noAssetsMeansNoDownload() throws {
        let json = #"{"tag_name":"v0.2.4","html_url":"https://github.com/x/y","assets":[]}"#
        #expect(try AppReleases.decode(Data(json.utf8)).macDownload == nil)
    }

    @Test func serverUpdateIsForAdminsOnNewerReleases() {
        var account = SampleData.account
        account.serverVersion = "0.2.5"
        account.latestServerRelease = ServerRelease(version: "0.2.6")
        #expect(account.serverUpdate?.version == "0.2.6")
        account.latestServerRelease = ServerRelease(version: "0.2.5")
        #expect(account.serverUpdate == nil)
        var person = SampleData.account
        person.user.role = .member
        person.serverVersion = "0.2.5"
        person.latestServerRelease = ServerRelease(version: "0.2.6")
        #expect(person.serverUpdate == nil)
    }
}
