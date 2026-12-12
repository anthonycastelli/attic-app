# Attic for Mac and iPhone

One multiplatform app for the Attic server. On a Mac it lives in the menu bar and puts
Attic in the Finder sidebar; on iPhone and iPad it's a four-tab app that also shows Attic
in the Files app.

## Repositories

This repo expects the shared API models checked out beside it:

```
Attic/
  AtticAPI/   shared Codable models (its own repo)
  Server/     the sync server
  Apple/      this repo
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
to each other. To build without a certificate:

```bash
xcodebuild -scheme Attic -destination 'platform=macOS' CODE_SIGNING_ALLOWED=NO build
```

For the iOS Simulator, ad-hoc signing keeps the entitlements, which the Keychain needs:

```bash
xcodebuild -scheme Attic -destination 'platform=iOS Simulator,name=iPhone 17' \
  CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= build
```

## Try it against a dev server

In the Server repo, run `swift run attic serve --dev`. Then in the app choose **Enter
Server Address**, type `http://127.0.0.1:8080`, and sign in as `alex` with
`attic-dev-password`. The Simulator reaches the Mac's localhost directly.

## Layout

| Path | What lives there |
| --- | --- |
| `Attic/Shared/` | App model, sign-in, discovery, change listener and Settings |
| `Attic/Mac/` | Menu bar, welcome and Finder setup screens |
| `Attic/iOS/` | Welcome, setup and the Files, Shared, Activity and Account tabs |
| `AtticFileProvider/` | The File Provider extension (Finder and Files) |
| `AtticFileProviderUI/` | Finder actions: links, sharing, file info, version history |
| `Packages/AtticKit/` | The client, Keychain and account storage, Finder action list |
| `Packages/AtticUI/` | Shared views such as the quota bar |
| `Packages/AtticSampleData/` | Sample data for previews and tests |
