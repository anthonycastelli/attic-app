# Attic for Mac and iOS

## Changelog

- Every fix or feature commit also adds a line to `CHANGELOG.md` under `## [Unreleased]`
  (Added, Changed, Fixed or Removed), written for people using the app. Docs-, test- and
  CI-only changes may skip it.
- To release, use the `release` skill (`.claude/skills/release`). It renames Unreleased to
  the version, sets `MARKETING_VERSION` and bumps `CURRENT_PROJECT_VERSION` in
  `Config/Attic.xcconfig`, commits `Release X.Y.Z`, pushes and runs `release.yml`.
  CI runs no tests or builds for now (AtticKit's tests need the private attic-api and
  housekit), so the skill runs `swift test` locally first; the workflow then makes the
  annotated `vX.Y.Z` tag and GitHub release from the changelog. Never push a `v` tag by hand.

## Localization

- String Catalogs, keyed by the English text (no dotted IDs). English only for now.
- Each target has its own: `Attic/Resources/Localizable.xcstrings` and `InfoPlist.xcstrings`,
  `AtticFileProviderUI/Localizable.xcstrings`, `AtticFileProvider/Localizable.xcstrings`, and
  an `InfoPlist.xcstrings` in each extension.
  `AtticKit` and `AtticUI` have `Resources/Localizable.xcstrings`.
- Every word a person sees goes through `LocalizedStringKey`, `LocalizedStringResource` or
  `String(localized:)`. Code in the Swift package names its own bundle
  (`String(localized: "…", bundle: .module)`, `Text("…", bundle: .module)`), or the string
  resolves against the app and never translates. Product names and placeholders like
  `attic.example.com` are marked "Don't translate".
- Finder action names (`NSExtensionFileProviderActionName` in `project.yml`) are looked up as
  keys in the `Localizable.xcstrings` of the extension that declares them: Copy Attic Link,
  Keep Downloaded and Remove Download in `AtticFileProvider`, the rest in `AtticFileProviderUI`. Builds don't extract them, so add
  each one there by hand ("manual").
- Xcode adds new strings to the catalogs when it builds. From the command line, build, then
  run `xcrun xcstringstool sync <catalog> --stringsdata <file>…` with the target's
  `.stringsdata` files from DerivedData.
