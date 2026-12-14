---
name: release
description: Release a new version of the Attic app for Mac and iOS. Brings CHANGELOG.md up to date, renames Unreleased to the new version, sets MARKETING_VERSION and bumps the build number, commits and pushes "Release X.Y.Z", starts the Build and Release workflow on GitHub, and follows it until the app builds and GitHub has made the annotated vX.Y.Z tag and release with the changelog's notes. Use when asked to release, ship, cut or tag a version of the app, make a new build or bump the version.
---

# Release the Attic app

GitHub tags the release, not you. Every push to `main` runs
`.github/workflows/release.yml`, which tests AtticKit and builds the app for macOS and the
iOS Simulator (unsigned). Releasing doesn't build again: the same workflow checks the
version, checks that the release commit's push run passed (waiting for it if it's still
running), and only then creates the annotated `vX.Y.Z` tag (its message is the version's CHANGELOG.md section) and the GitHub
release. Never push a `v` tag by hand: a failed build must leave no tag, so the same version
can run again. The workflow doesn't sign or upload to App Store Connect; that stays separate.

The build needs the `ATTIC_CI_TOKEN` secret (read access to attic-api and housekit). If
`gh secret list -R anthonycastelli/attic-app` doesn't show it, stop and tell the user how to
add it (README › Releasing); don't create tokens yourself.

Stage only the files named here, never `git add -A`.

## 1. Check the starting point

```bash
git fetch origin --tags
git status -sb
git describe --tags --abbrev=0 2>/dev/null || echo "no release yet"
```

Be on `main`, level with `origin/main` (pull with `--rebase` if behind). Everything in this
release must already be committed and pushed: the workflow builds what is on GitHub, with
AtticAPI and HouseKit from their `main` branches. If the app relies on AtticAPI changes, make
sure those are pushed too (and suggest releasing AtticAPI).

Then make sure `origin/main`'s push run passed before writing a release on top of it. Every
push to main runs the workflow (AtticKit's tests and both builds):

```bash
gh run list -R anthonycastelli/attic-app -w release.yml -e push -c "$(git rev-parse origin/main)" \
  --json databaseId,status,conclusion,url
```

`success`: go on. Still running: wait for it. `failure`: don't release; fix it in a normal
commit, push, and wait for that push's run to pass.

## 2. Bring the changelog up to date

```bash
last=$(git describe --tags --abbrev=0 2>/dev/null)
git log --reverse --format='%h %s%n%b' ${last:+$last..}origin/main
```

Compare those commits with `## [Unreleased]` in CHANGELOG.md and add a line for any fix or
feature that's missing, under Added, Changed, Fixed or Removed, written for people using the
app (say Mac or iPhone when it's only on one). Docs-, test- and CI-only commits can be left
out. Drop empty headings. If nothing user-facing changed since the last tag, say so and stop.

## 3. Pick the version

Use the version the user gave. With no release yet, the first is the current
`MARKETING_VERSION` in `Config/Attic.xcconfig` (0.1.0). Otherwise bump the patch of the last
tag; suggest a minor bump for a notable feature set, and ask before a major one. The version
must be new (`git rev-parse -q --verify refs/tags/vX.Y.Z` prints nothing).

## 4. Write the release into the changelog and build settings

In CHANGELOG.md:

- Rename `## [Unreleased]` to `## [X.Y.Z] - YYYY-MM-DD` (today) and put a new empty
  `## [Unreleased]` above it.
- At the bottom, point `[Unreleased]` at
  `https://github.com/anthonycastelli/attic-app/compare/vX.Y.Z...HEAD` and add
  `[X.Y.Z]: https://github.com/anthonycastelli/attic-app/compare/vPREV...vX.Y.Z`, or for
  the first release `.../attic-app/releases/tag/vX.Y.Z`.

In `Config/Attic.xcconfig`, set `MARKETING_VERSION = X.Y.Z` and add 1 to
`CURRENT_PROJECT_VERSION` (leave it as is for the first release if it's still 1). The
workflow refuses a version that doesn't match `MARKETING_VERSION`.

Show the user the new section and versions before going on.

## 5. Commit and push

```bash
git add CHANGELOG.md Config/Attic.xcconfig
git commit -m "Release X.Y.Z"
git push origin main
```

## 6. Start the build

```bash
gh workflow run release.yml -R anthonycastelli/attic-app -f version=X.Y.Z
sleep 5
gh run list -R anthonycastelli/attic-app -w release.yml -L 1 --json databaseId,headSha,status,url
```

Start it right after the push: it waits for the release commit's own push run. Check the
run's `headSha` is the release commit (`git rev-parse HEAD`), give the user its URL, and
follow it in the background:

```bash
gh run watch <run-id> -R anthonycastelli/attic-app --exit-status --interval 60
```

## 7. Finish

When the run succeeds:

```bash
git fetch origin --tags --force
git tag -n99 vX.Y.Z | head -20
gh release view vX.Y.Z -R anthonycastelli/attic-app --json url,name
```

Report the release URL. If the run fails, nothing is tagged: read
`gh run view <run-id> --log-failed`, explain it, fix it in a normal commit, push, and run the
workflow again with the same version. A failure in "Get the shared API code" or package
resolution usually means `ATTIC_CI_TOKEN` is missing or expired. After a fix, the rerun
releases the new commit once that commit's push run passes.

Don't push a change to `.github/workflows/` while a release runs: GitHub won't let the
workflow's token tag a commit whose workflow files differ from `main`'s ("Resource not
accessible by integration (HTTP 403)"). Run the workflow again with the same version to
release `main`'s current commit.
