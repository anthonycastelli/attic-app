# Attic for Mac and iPhone

One multiplatform app for the Attic server. On a Mac it lives in the menu bar and puts
Attic in the Finder sidebar; on iPhone and iPad it's a four-tab app that also shows Attic
in the Files app.

**New to Attic?** Install the server first: the [Getting started guide](https://github.com/anthonycastelli/attic-server/blob/main/docs/getting-started.md)
takes about 15 minutes. Then come back here for the app, or see [Apps](https://github.com/anthonycastelli/attic-server/blob/main/docs/apps.md) for how it works.

<a href="https://github.com/sponsors/anthonycastelli"><img src="https://img.shields.io/badge/Sponsor-%E2%9D%A4-ea4aaa?style=flat-square&logo=githubsponsors&logoColor=white" alt="Sponsor Attic on GitHub"></a>

<p align="center">
  <img src="docs/screenshots/mac-setup.png" alt="Adding Attic to Finder, with the menu bar window" width="49%">
  <img src="docs/screenshots/mac-settings-dark.png" alt="Finder and Sync settings with the menu bar window, in dark mode" width="49%">
</p>
<p align="center">
  <img src="docs/screenshots/iphone-files.png" alt="The Files tab on iPhone" width="24%">
  <img src="docs/screenshots/iphone-folder-dark.png" alt="A folder on iPhone, in dark mode" width="24%">
  <img src="docs/screenshots/iphone-photo-dark.png" alt="A photo opened from Attic on iPhone" width="24%">
  <img src="docs/screenshots/iphone-shared.png" alt="Shared folders and links on iPhone" width="24%">
</p>

## Features

**On the Mac**
- **Finder.** Attic shows up under Locations. Files download when you open them, and Keep
  Downloaded in the right-click menu keeps any file or folder offline.
- **Right-click actions** for Copy Attic Link, Copy Private Link, Share With, View on Attic,
  File Info and Version History. Choose which ones show in Settings › Finder.
- **A menu bar window** with your storage, sync status and recent activity.
- **Notifications** as soon as someone adds files to a folder you share.

**On iPhone and iPad**
- **Four tabs** for Files, Shared, Activity and Account, and Attic in the Files app.
- **Camera Uploads** backs up your photos and videos to Attic.
- **Request Files, comments and stars** from any file or folder's menu.
- **Deleted Items** on every folder, to restore what was deleted from it.

**On both**
- **Finds your server** on the network over Bonjour, signs in with a password, an invite,
  a passkey, or Apple or Google, and switches between home and public addresses as you
  move.
- **Search** that shows the passage that matched when a file is found by the words inside.
- **Spotlight** finds everything in Attic, even in folders never opened on this device.
- **Shortcuts and Siri:** Upload to Attic and Get Attic Link.
- **Widgets** for the Home Screen, Lock Screen and Mac desktop: storage left and recent files.
- **Sharing.** Share folders with people, and make public or private links with a
  password, expiry date and download limit.
- **Manage Storage** shows what takes up your space, with duplicates and your largest files.
- **Resumable uploads** in chunks, with transfers shown as they go.

## Repositories

This repo expects the shared API models checked out beside it:

```
Attic/
  AtticAPI/   attic-api: shared Codable models
  Server/     attic-server: the sync server
  Apple/      attic-app: this repo
```

Clone all three into one folder, under these folder names (the packages refer to
`../AtticAPI`, and the Docker build copies `AtticAPI/` and `Server/`):

```bash
mkdir Attic && cd Attic
git clone https://github.com/anthonycastelli/attic-api.git AtticAPI
git clone https://github.com/anthonycastelli/attic-server.git Server
git clone https://github.com/anthonycastelli/attic-app.git Apple
```

## Build

The Xcode project is generated from `project.yml` and isn't checked in:

```bash
xcodegen
open Attic.xcodeproj
```

Signing uses team `2926P5R4E2` and bundle IDs under `com.anthony` (set in
`Config/Attic.xcconfig` and `project.yml`). The app and both extensions share the app
group `group.com.anthony.Attic` and a Keychain group, so they need a signed build to talk
to each other.

On the Mac, Debug builds are a separate app, **Attic Debug**: bundle IDs under
`com.anthony.Attic.debug`, their own app group and Keychain group, and their own location in
Finder's sidebar. Running from Xcode never takes over the Attic folder or sign-in of the
Release copy in Applications, and the two can run side by side, each signed in on its own.

To build without a certificate:

```bash
xcodebuild -scheme Attic -destination 'platform=macOS' CODE_SIGNING_ALLOWED=NO build
```

For the iOS Simulator, ad-hoc signing keeps the entitlements, which the Keychain needs:

```bash
xcodebuild -scheme Attic -destination 'platform=iOS Simulator,name=iPhone 17' \
  CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= build
```

## Sign in with Apple and Google

The app has the Sign in with Apple capability (`com.apple.developer.applesignin` in
`project.yml`), so the App ID needs it too; Xcode adds it when it signs with your team.
The system's Apple sheet only works in a signed build with a provisioning profile, not in
the ad-hoc Simulator build above. If you change the bundle ID, set `ATTIC_APPLE_APP_IDS`
on the server to match. Google sign-in opens in a browser sheet and comes back on the
`attic://auth` address. Server setup is in the Server repo's `docs/sign-in.md`.

## Try it against a dev server

In the Server repo, run `swift run attic serve --dev`. Then in the app choose **Enter
Server Address**, type `http://127.0.0.1:8080`, and sign in as `alex` with
`attic-dev-password`. The Simulator reaches the Mac's localhost directly.

## Releasing

Fixes and features go under **Unreleased** in [CHANGELOG.md](CHANGELOG.md) as they land. To
release, ask Claude to release (the `release` skill), or by hand: rename Unreleased to
`## [X.Y.Z] - date`, set `MARKETING_VERSION` and bump `CURRENT_PROJECT_VERSION` in
`Config/Attic.xcconfig`, commit `Release X.Y.Z`, push, then

```bash
gh workflow run release.yml -R anthonycastelli/attic-app -f version=X.Y.Z
```

The workflow checks the version, tags the commit `vX.Y.Z` with the changelog's notes and
publishes a GitHub release. It doesn't build or test: AtticKit's tests need the private
AtticAPI and HouseKit, so run them on your Mac before releasing:

```bash
swift test --package-path Packages/AtticKit
```

### The Mac disk image

Archive the Mac app in Xcode (Product › Archive, then Distribute App › Direct Distribution,
which signs it with Developer ID and notarizes it), then make the disk image from the
exported app:

```bash
Tools/dmg/make-dmg.sh --notarize attic-notary --upload ~/Desktop/Attic.app
```

It makes `build/dmg/Attic-X.Y.Z-mac.dmg`: Attic on the left, an arrow, and a link to
Applications on the right, over Attic's background (`Tools/dmg/background.swift` draws it at
1x and 2x). It signs the image with the keychain's Developer ID Application identity,
notarizes and staples it with the `attic-notary` profile (make it once with
`xcrun notarytool store-credentials attic-notary`), and `--upload` attaches it to the
version's GitHub release. The app's Update button downloads the release's `-mac.dmg`, and
opens the release page when there isn't one. Leave out `--notarize` or `--upload` to skip
those steps, and see `--help` for the rest. Arranging the window drives Finder, so the
first run asks to let Terminal control it.

## Layout

| Path | What lives there |
| --- | --- |
| `Attic/Shared/` | App model, sign-in, discovery, change listener and Settings |
| `Attic/Mac/` | Menu bar, welcome and Finder setup screens |
| `Attic/iOS/` | Welcome, setup and the Files, Shared, Activity and Account tabs |
| `AtticFileProvider/` | The File Provider extension (Finder and Files) |
| `AtticFileProviderUI/` | Finder actions: links, sharing, file info, version history |
| `Packages/AtticKit/` | Three libraries: `AtticKit` (the client, Keychain and account storage, Finder action list), `AtticUI` (shared views such as the quota bar) and `AtticSampleData` (previews and tests) |

## Support Attic

Attic is built and maintained by one person in their spare time. If it's useful to you,
please consider [sponsoring it on GitHub](https://github.com/sponsors/anthonycastelli).

## License

Attic is source-available under the [Functional Source License 1.1, Apache 2.0 future license](LICENSE.md) (FSL-1.1-ALv2).
You can use, self-host, modify and share it, for yourself, your family or your company.
You can't sell it, or a hosted service built on it, as a product that competes with Attic.
Two years after each release, that release also becomes available under the Apache License 2.0.
