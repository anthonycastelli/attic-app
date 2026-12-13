# Attic for Mac and iOS

## Changelog

- Every fix or feature commit also adds a line to `CHANGELOG.md` under `## [Unreleased]`
  (Added, Changed, Fixed or Removed), written for people using the app. Docs-, test- and
  CI-only changes may skip it.
- To release, use the `release` skill (`.claude/skills/release`). It renames Unreleased to
  the version, sets `MARKETING_VERSION` and bumps `CURRENT_PROJECT_VERSION` in
  `Config/Attic.xcconfig`, commits `Release X.Y.Z`, pushes and runs `release.yml`, which
  tests and builds for macOS and iOS and only then makes the annotated `vX.Y.Z` tag and
  GitHub release from the changelog. Never push a `v` tag by hand.
