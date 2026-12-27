# Sync and cloud backup: Google Drive or Dropbox (Figma 7.32–7.35, 0.10–0.12)

## How it works

- Each device writes **only its own file** to Google Drive's hidden app folder (`appDataFolder`, scope
  `drive.appdata`) or Dropbox's `Apps/Booktale`: `booktale-sync-<device id>.json.zst`. Both services hold the
  same files and merge the same way; only the transport differs (`drive.rs`, `dropbox.rs`). Two devices never write the same file, so nothing is
  overwritten and there are no upload races or lock files.
- Syncing reads the other devices' files (only those whose Drive `version` changed) and merges them into the
  library (`crates/bt-core/src/sync.rs`). Records use stable keys (`book_key`, chapter index, shelf name), never
  row ids.
- Merge rules: a novel's library state, reading position, each note, bookmark and shelf is last-writer-wins
  (hybrid clock: a stamp never goes back behind one already seen, so clock skew can't undo an edit). Read and
  bookmarked chapters have a stamp **per chapter**, so reading on two devices offline keeps both. Deletes are
  tombstones. The merge is order-independent and repeatable: every device ends up the same.
- Each device's file also serves as its Drive backup: Choose a Backup (0.12) lists them by device.
- Synced: library, hidden, shelves, reading position, read/bookmarked chapters, highlights and notes, bookmarks,
  reading statistics. Not synced: settings (reader settings optional), downloaded text, covers you set, voice-note
  audio.
- Reading statistics: minutes add up across devices, so each device publishes only its own minutes under its own id
  (`time␟book␟device␟day` → {hour: seconds}; stored with `reading_time.src`) and Statistics sums every device's
  rows: an hour read on two phones counts both. Chapters read to the end (`cday␟book` → {index: day}) only grow,
  keeping the earlier day. Novels not in the library (history only) aren't synced, so neither is their time.
- Reading place: saved (and synced) only once the reader moves off where a chapter opened or stays 10 s, so a
  mistaken open changes nothing. "Furthest chapter" and unread counts come from read marks (reaching a chapter's
  end), which merge chapter by chapter, so every device agrees.
- Reader settings (theme, font, size, layout) sync only when Sync Settings › Reader Settings is on (off by default);
  off means a device neither sends nor takes them. A novel's own look isn't synced.
- Requests per sync: list the files (1), download only the other devices' files that changed, upload this
  device's file only when its records changed (a quiet sync is just the list); Dropbox adds one token refresh.
  A "slow down" reply (429, or Drive's rate-limit 403) waits out `Retry-After` (else 5 min, at most 1 h) with no
  requests at all, and Couldn't sync says so.
- Testing background sync now (debug builds): `adb shell am start -n app.booktale/.MainActivity --ez syncWorker true`.
- When (Sync Settings, like Komikku): in the background every 30 minutes … weekly or off (WorkManager
  `SyncWorker`, Rust over JNI, optional Wi-Fi only; default every 12 hours), plus opening the app, coming back to
  it, leaving it and closing a novel (each can be turned off; at most every 2 minutes), and Sync Now. In the
  background Drive's token comes from Play services silently; if Google wants the person again, the app shows
  Couldn't sync › Sign In.

## One-time Google Cloud setup (needed before sign-in works)

Done for debug builds (2026-12-22): project "Booktale" (`symmetric-hull-518516-m2`), consent screen in Testing
with `drive.appdata`, Android client for `app.booktale` with the debug SHA-1. Each Google account that signs in
must be listed under Audience › Test users. Release builds need a second Android client with the release SHA-1.

Android uses Google Identity Services' `AuthorizationClient` (play-services-auth). No client ID or secret goes in
the code: Google matches the app by package name and signing certificate.

1. In Google Cloud Console, make a project and enable the **Google Drive API**.
2. Google Auth Platform › Branding and Audience: External app named Booktale. While in Testing, add the Google
   accounts that will sign in as test users.
3. Data Access: add the scope `https://www.googleapis.com/auth/drive.appdata`.
4. Clients › Create client › **Android**: package `app.booktale` and the signing certificate's SHA-1.
   Debug key on the build machine: `8A:5B:D1:E5:A5:F1:31:26:F0:85:A5:77:5A:14:8C:7F:B3:B2:85:BC`
   (`keytool -list -v -keystore ~/.android/debug.keystore -alias androiddebugkey -storepass android`).
   Add a second Android client for the release key when there is one. Play App Signing has its own SHA-1.
5. Before a public release, publish the app in Google Auth Platform (Google may ask for verification).

Until then, sign-in ends with "Google Drive sign-in isn't set up in this build."
A fork registers its own package and key the same way; nothing in the code changes.

## One-time Dropbox setup (optional)

Dropbox uses OAuth 2 PKCE with offline access: no app secret, only the app key, which isn't secret but is kept
out of the repo so each build registers its own app.

1. At dropbox.com/developers/apps, create an app: Scoped access, **App folder**, name Booktale.
2. Permissions: `files.content.read`, `files.content.write` (and the default `files.metadata.read`). Submit.
3. Settings › OAuth 2 › Redirect URIs: add `db-<app key>://1/connect`. Allow public clients (PKCE) stays on.
4. Put the key in `ui/android/local.properties` as `dropbox.appKey=<app key>` (or `DROPBOX_APP_KEY` in the
   environment) and rebuild. "Use Dropbox Instead" (7.34) and "From Dropbox" (0.10) appear only then.
5. Settings › Development users › **Enable additional users**, or only your own account can sign in (up to 500).
6. Apply for production status soon after release. Dropbox reviews it once 50 people have linked the app; without
   approval within two weeks of that, new people can't link it. The app's name can't change after approval.

The refresh token is sealed by the Android Keystore (like AI keys); a backup restored on another phone can't open
it, so that phone signs in to Dropbox again. Sign-in opens in a Custom Tab over the app; Dropbox's redirect comes
back through `DropboxRedirect`, which hands it to the app's own task and closes the tab. If Android closes Booktale
while the tab is open (low memory), the sign-in is lost and has to be started again.

"Not the right account? Change" on Choose a Backup (0.12) takes back the Google account's Drive grant (Google's
account sheet shows again) or, for Dropbox, drops the token and asks Dropbox to sign in afresh.

## Books from Dropbox and OneDrive (optional)

Browse › Sources › Cloud & Catalogues can list and download the reader's own EPUB, PDF and TXT files. This is separate
from sync and needs its own app ids; a build without them hides those two rows.

- Dropbox: a second app at dropbox.com/developers/apps, Scoped access, **Full Dropbox**, scopes `files.metadata.read`
  and `files.content.read` only, redirect `app.booktale://oauth/books_dropbox`. (The sync app is App folder, so it can't
  see the reader's books.) `tracker.books_dropbox.clientId=<app key>` in `ui/android/local.properties`.
- OneDrive: a public client registration at portal.azure.com, delegated `Files.Read` and `offline_access`, redirect
  `app.booktale://oauth/books_onedrive`. `tracker.books_onedrive.clientId=<client id>`.
