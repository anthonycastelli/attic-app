# Changelog

Every fix and feature in the Attic app for Mac, iPhone and iPad, newest first. Each released
version's section becomes the notes on its `v` tag and GitHub release.

Entries go under **Unreleased** as they land, grouped as Added, Changed, Fixed or Removed.
Releasing renames Unreleased to the version and date and sets `MARKETING_VERSION` to match
(the `release` skill does it).

## [Unreleased]

## [0.2.6] - 2026-12-29

### Added

- Notifications has its own section in Settings (in Account on iPhone and iPad), with a switch
  for each type: comments, mentions, files added to shared folders, files sent to your
  requests, copied links and Attic updates. Another switch turns their sounds off.
- Uploads and downloads in Recent Activity show how much time is left, for each file and for
  everything still moving.

### Changed

- Several notifications arriving at once make a sound only when one is a mention or a file
  sent to your request.

### Fixed

- Open the Admin Console opens your public address when you have one, so it works away from
  home (needs server 0.2.9 or later).
- Files added on another device or by someone you share a folder with appear in Finder while
  Attic isn't open, and right after your Mac wakes or changes networks instead of up to a
  minute later.
- Downloads show their progress in Finder and in Activity. They sat at zero until the file was
  done.
- At home, Attic keeps using your home network. About a week after signing in, a routine
  certificate change on the server made the app go through your public address instead, so
  downloads were slow to start and slow to finish (needs server 0.2.9 or later).
- After two people edited the same file, your next save could replace the other person's
  version. Attic now fetches their version once your edit is safe in the conflicted copy.
- A download that raced with someone else's change could be marked as the newer version, and
  the next save would then undo that change.
- Large uploads no longer end as a "conflicted copy" of themselves when the server takes a
  while to check them, or when the network changes at the last moment.
- Uploads and downloads that failed while the server was out of reach start again as soon as
  it answers, instead of waiting on the system.
- Leaving home no longer leaves Finder or Files offline for a few minutes, or until a restart
  when remote access was turned on after the app started.
- Signing in at a public address the server doesn't know about keeps working after sign-in.
- Packages such as .rtfd documents and Xcode projects sync as folders instead of failing.
- Camera Uploads keeps track per account: a second person signing in on the same iPhone
  turns it on for themselves, and their photos aren't skipped as already backed up. It also
  carries on when Wi-Fi comes back.
- View on Attic in File Info opens on iPhone and iPad.

## [0.2.5] - 2026-12-20

### Added

- Attic says when a new version is out, with one notification per version. On the Mac it's in the menu bar panel, and Update downloads the new version from GitHub and opens it. On iPhone and iPad it's at the top of Account, and opens TestFlight or the release page. Admins also hear when their server has an update, with a link to Server › Update in Attic on the web (needs a server that reports it).

### Changed

- Files uploading or downloading now show in Recent Activity with their own progress bar, in place of the separate transfers section above it, on Mac and iPhone.
- Activity on iPhone shows the folder path under each item from your server, so you can tell which Traps_01 someone added files to (needs a server that sends it).

### Fixed

- If this device's saved sign-in is missing from the Keychain, Attic now asks you to sign in again instead of starting with an account it can't use.

## [0.2.4] - 2026-12-15

### Added

- Activity shows files uploading and downloading as they go: an overall bar with how many files and bytes are left, and the largest files in flight, each with its own progress. On the Mac it's in the menu bar; on iPhone and iPad, at the top of the Activity tab.

## [0.2.3] - 2026-12-15

### Fixed

- A brief server error no longer shows "couldn't connect to the server" in Finder: the app
  tries again itself after a moment, so saves and opens carry on.
- Opening a file that isn't downloaded yet takes one round trip to the server instead of
  two, which adds up when git or a build reads many files.

## [0.2.2] - 2026-12-15

### Added

- **Sign Out…** in the Mac menu bar's More menu, next to Settings and Quit.

### Fixed

- The app no longer signs you out, and the Attic folder no longer disappears from Finder,
  after the Mac sleeps or the network drops while it renews your sign-in, or when the
  Keychain can't be read for a moment. With server 0.2.2 or later, a renewal whose reply
  was lost is simply tried again.
- Signing out on the Mac keeps files that hadn't uploaded yet in a folder Finder opens,
  instead of deleting them with the rest of Attic's folder.
- The Mac app can be exported with Developer ID and notarized: it signs in with Apple in the
  browser sheet, like Google, since Developer ID apps can't use the system's Sign in with
  Apple. Connecting Apple to your account on a Mac happens on Account on the web. Needs Sign
  in with Apple for the web set up on the server.

## [0.2.1] - 2026-12-14

### Added

- Spotlight finds everything in Attic, on the Mac and in the Files app, including files in
  folders you never opened on that device. Needs Attic server 0.2.1 or later, and a big
  library takes a while to index the first time.
- **Manage Storage** in Account (iPhone) and Settings › Account (Mac) shows what takes up your
  space by kind of file, then duplicates, old videos and your largest files, to move to the
  trash.
- Shortcuts and Siri: **Upload to Attic** (into the folder you choose), **Get Attic Link**
  and **Get Space Left in Attic**.
- Widgets for the Home Screen, Lock Screen and the Mac desktop: storage left, and the files
  that changed most recently with how many Activity notifications are new.
- On the Mac, Settings › Sync lists everything kept downloaded on this Mac, to stop keeping
  or add to with **Keep Downloaded…**.

## [0.1.0] - 2026-12-14

The first release. On the Mac, Attic lives in the menu bar and puts your server in Finder
through a File Provider: files download when opened, edits, moves and deletes sync back,
and Finder's right-click menu copies links, shares folders and shows versions. On iPhone and
iPad it's a file browser with Files app support, sharing, activity and account tabs.

### Added

- Camera Uploads on iPhone: backs up your photos and videos to Camera Uploads in your
  Attic, in a folder per year and named by when each was taken, while Attic is open and in
  the background. Turn it on in Account. It can leave videos out, and waits for Wi-Fi unless
  you allow cellular data.
- Photos, videos, PDFs and songs show their picture in the file list on iPhone, and in
  Finder and the Files app without downloading them.
- Search shows the passage that matched when a file is found by the words inside it.
- On iPhone, a folder's ⋯ menu has Deleted Items, to restore what was deleted from it,
  and Rewind Folder…, to put it back as it was at an earlier time after seeing what changes.
- On iPhone, Activity has a For You list of what others did in your shared folders, who
  mentioned you, new comments and files sent to your requests, with a badge for unread
  ones.
- Star files and folders from their menu on iPhone and find them under Starred at the top
  of Files, next to Recent, which lists the files changed most recently on the server.
- Comments on files from their menu on iPhone. Type @ and a username to let someone know.
- Request Files… in a folder's ⋯ menu on iPhone makes a link anyone can use to send files
  into it, without seeing what's already there.
- Shared shows how often a link was opened, when last, and how many downloads it has left.
- Activity notifications: on the Mac they arrive as soon as someone adds files to a folder
  you share, comments, mentions you or sends files to your request, while Attic is in the
  menu bar. On iPhone, Attic checks when iOS gives it time in the background, so they can
  arrive late, and the app icon shows how many are unread. Opening one goes to Activity
  (the web page on the Mac). Turn them off in Account on iPhone or General on the Mac.

- Sign In with a Passkey, through the server's page in a browser sheet, with no two-factor
  code. Account links to the web page that adds and removes passkeys. Needs a server with
  passkey support.
- Finds Attic servers on the network over Bonjour, and signs in with a password, an invite,
  the sign-in code scanner, or Sign in with Apple and Google.
- Switches between the home and public address as the network changes, pinning the home
  certificate, and follows a changed remote address without signing in again.
- Uploads in resumable chunks, keeps files downloaded when asked, and shows transfers,
  recent activity and a pause switch in the menu bar.
- Shares folders with people and makes public or private links from Finder and iPhone,
  with a setting for how long public links last. Links can be set to never expire when the
  server allows it, and choices past the server's limit can't be picked.
- Admins can set a person's password from the app.
- Shows total storage with a colored meter for everyone.
- Onboarding and What's New on iPhone, and the Liquid Glass app icon on Mac and iPhone.
- On the Mac, Keep Downloaded and Remove Download in Finder's right-click menu. Keep
  Downloaded saves a file or a whole folder on this Mac and keeps it up to date. Remove
  Download frees the space but leaves the file in Attic, ready to download again when you
  open it. Either can be hidden in Settings › Finder.

### Changed

- Copy Attic Link copies without opening a window in Finder or the Files app. A
  notification says the link was copied and shows it.
- On the Mac, Keep Downloaded and Remove Download work without opening a window.

### Fixed

- Attic on iPad turns to every orientation, upside down included, as Split View and
  Stage Manager need.
- On the Mac, Settings and the Welcome window open in front and ready to use, instead of
  behind other apps and greyed out. Attic shows in the Dock while one of them is open.
- Recent Activity and the Activity tab show renames, moves, new folders and deletions, not
  only uploads and downloads.
- Changes made on another device show up promptly again. Waiting for them timed out every
  30 seconds on a quiet server, and a change made right then could be missed.
- On iPhone and iPad, upload progress shows its percentage the way your language writes it.
- On the Mac, Remove Download works on a file that's open, such as a video playing in
  Finder's preview. It used to fail with "Unable to Remove Download"; the file is now freed as
  soon as it's closed.

[Unreleased]: https://github.com/anthonycastelli/attic-app/compare/v0.2.6...HEAD
[0.2.6]: https://github.com/anthonycastelli/attic-app/compare/v0.2.5...v0.2.6
[0.2.5]: https://github.com/anthonycastelli/attic-app/compare/v0.2.4...v0.2.5
[0.2.4]: https://github.com/anthonycastelli/attic-app/compare/v0.2.3...v0.2.4
[0.2.3]: https://github.com/anthonycastelli/attic-app/compare/v0.2.2...v0.2.3
[0.2.2]: https://github.com/anthonycastelli/attic-app/compare/v0.2.1...v0.2.2
[0.2.1]: https://github.com/anthonycastelli/attic-app/compare/v0.1.0...v0.2.1
[0.1.0]: https://github.com/anthonycastelli/attic-app/releases/tag/v0.1.0
