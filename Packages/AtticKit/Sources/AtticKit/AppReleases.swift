import AtticAPI
import Foundation

/// A release of the Attic app from its GitHub releases: the version, its page and notes,
/// and the files attached to it (a Mac build, when the release has one).
public struct AppRelease: Codable, Sendable, Hashable {
    public var version: String
    public var url: URL
    public var publishedAt: Date?
    public var notes: String?
    public var assets: [Asset]

    public struct Asset: Codable, Sendable, Hashable {
        public var name: String
        public var downloadURL: URL
        public var size: Int64

        public init(name: String, downloadURL: URL, size: Int64) {
            self.name = name
            self.downloadURL = downloadURL
            self.size = size
        }
    }

    public init(version: String, url: URL, publishedAt: Date? = nil, notes: String? = nil, assets: [Asset] = []) {
        self.version = version
        self.url = url
        self.publishedAt = publishedAt
        self.notes = notes
        self.assets = assets
    }

    /// The Mac app to download: a disk image or a zip, preferring one named for the Mac.
    public var macDownload: Asset? {
        let installable = self.assets.filter { asset in
            let name = asset.name.lowercased()
            return name.hasSuffix(".dmg") || name.hasSuffix(".zip") || name.hasSuffix(".pkg")
        }
        let notIOS = installable.filter { !$0.name.lowercased().contains("ios") && !$0.name.lowercased().hasSuffix(".ipa") }
        return notIOS.first { $0.name.lowercased().contains("mac") } ?? notIOS.first
    }

    /// Whether this release is newer than `version`, such as the running app's.
    public func isNewer(than version: String) -> Bool {
        ReleaseVersion.isNewer(self.version, than: version)
    }
}

/// Reads the newest app release from GitHub. Unauthenticated, so GitHub allows about 60
/// calls an hour from one address; the app checks every few hours.
public struct AppReleases: Sendable {
    public static let repository = "anthonycastelli/attic-app"

    public var repository: String
    public var session: URLSession

    public init(repository: String = Self.repository, session: URLSession = .shared) {
        self.repository = repository
        self.session = session
    }

    /// The releases page, for when there's nothing to download.
    public var releasesPage: URL { URL(string: "https://github.com/\(self.repository)/releases/latest")! }

    public func latest() async throws -> AppRelease {
        var request = URLRequest(url: URL(string: "https://api.github.com/repos/\(self.repository)/releases/latest")!)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        request.timeoutInterval = 20
        let (data, response) = try await self.session.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return try Self.decode(data)
    }

    struct GitHubRelease: Decodable {
        var tag_name: String
        var html_url: URL
        var published_at: Date?
        var body: String?
        var assets: [GitHubAsset]?
    }

    struct GitHubAsset: Decodable {
        var name: String
        var browser_download_url: URL
        var size: Int64
    }

    static func decode(_ data: Data) throws -> AppRelease {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let release = try decoder.decode(GitHubRelease.self, from: data)
        guard let version = ReleaseVersion(release.tag_name) else {
            throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "\(release.tag_name) isn't a version"))
        }
        return AppRelease(
            version: version.description,
            url: release.html_url,
            publishedAt: release.published_at,
            notes: release.body,
            assets: (release.assets ?? []).map { AppRelease.Asset(name: $0.name, downloadURL: $0.browser_download_url, size: $0.size) },
        )
    }
}
