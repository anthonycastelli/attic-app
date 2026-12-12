import Foundation
import HouseKit

/// Attic's release notes, shown once after an update by HouseKit's
/// `.whatsNewSheet(_:isEligible:)`.
///
/// Add an entry for a release that changes something people will notice: the highlights,
/// not every fix. An entry is optional; a fix release without one shows nothing to anyone
/// who has seen the minor release's notes. `-showWhatsNew` in a debug build shows them.
enum AtticWhatsNew {
    /// `.version` for the App Store. Switch to `.build` for a TestFlight run with notes per
    /// build, and back before the release is archived.
    static let keying: WhatsNewKeying = .version

    static let releases = WhatsNewReleases(keying: Self.keying, entries: [
        WhatsNew(
            version: "0.1.0",
            title: "What's New in Attic",
            features: [
                .init(
                    "Search Everything",
                    detail: "The search button at the end of the tab bar finds files and folders by name anywhere in your Attic.",
                    symbol: "magnifyingglass",
                ),
                .init(
                    "Previews on the Web",
                    detail: "Shared links and the web pages now show photos, video, music, PDFs, text and Markdown right in the browser, with Picture in Picture for video.",
                    symbol: "play.rectangle",
                ),
                .init(
                    "Shorter Links",
                    detail: "If your Attic has a short domain set up, Copy Link gives the short address.",
                    symbol: "link",
                ),
            ],
        ),
    ])
}
