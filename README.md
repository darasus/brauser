# Brauser

A browser for macOS, with an iPhone and iPad app beside it. The page fills the window, one glass address bar floats over it, and the tabs sit down the side.
Pages render in WebKit, the engine Safari uses.

Earlier versions were controlled by voice. The last one is at the tag `last-with-voice`.

## Run

```bash
brew install xcodegen
xcodegen generate
open Brauser.xcodeproj
```

Or from the command line:

```bash
xcodebuild -project Brauser.xcodeproj -scheme Brauser -derivedDataPath build/DD build
open build/DD/Build/Products/Debug/Brauser.app
```

Needs macOS 26+ (iOS 26+ for the iPhone app) and Xcode 26+.

Brauser opens as a normal window. Press ⌃⌘F to go full screen; `--args -startFullScreen YES` opens it that way.

## On the iPhone and iPad

```bash
xcodebuild -project Brauser.xcodeproj -scheme BrauserMobile -destination 'generic/platform=iOS Simulator' -derivedDataPath build/DD build
```

Or pick the **BrauserMobile** scheme in Xcode and run it on a simulator or a device. It is the same
browser under a phone's screens: the page edge to edge, a glass address bar at the bottom,
and a small pill with the site's name while you read. Tap the bar to type;
a row above it has **Tabs**, **New Tab** and **More** (back, forward, reload, find, history, bookmarks,
downloads, passwords). Pinned tabs, bookmarks and history are kept on the phone itself. Tabs open as a sheet: tap one to go to it, swipe to close it. Saved passwords
and passkeys work as on the Mac, behind Face ID. The iOS Simulator has no Secure Enclave, so there
the vault key is an ordinary file.

## Use

| Key | Does |
|---|---|
| Click the bar or ⌘ L | Type an address or a search |
| ⌘ T | The same, in a new tab. The tab is made once there is somewhere to go |
| ⌘ Return, ⌘-click | Open in a new tab |
| ⌘ W, ⇧⌘ T | Close a tab, bring the last closed tab or window back |
| ⌘ 1 … ⌘ 9, ⌃ Tab | Go to a tab (⌘ 9 is the last), the next one |
| ⌘ N, ⇧⌘ N | New window, new private window |
| ⌘ S | Show or hide the list of tabs |
| ⌘ F, ⌘ G | Find on the page, the next match |
| ⌘ +, ⌘ −, ⌘ 0 | Zoom, kept for each site |
| ⌘ D, ⌥⌘ B, ⌘ Y | Bookmark the page, show bookmarks, show history |
| ⌥⌘ L | Downloads |
| ⌘ P, ⌘ O | Print, open a file |
| Esc | Close what is open above the bar |

**The address bar** suggests while you type: open tabs, bookmarks, visited pages, things Brauser can do ("downloads", "private") and what the search engine suggests. The first line is what Return does, and the rest of an address you know is filled in behind the cursor (Tab or → takes it). Pages count more the more often, and the more lately, you used them. Suggestions from the search engine can be turned off in Settings; addresses are never sent, and private windows send nothing.

**At rest** the bar shows the site; the buttons for back, forward and more come when the pointer is near. While you read, the page blurs and fades into its own colour under it, and scrolling down reshapes it into a small pill with the site's name. The page keeps 84 points free at its end (`WKWebView.obscuredContentInsets`), so a site's footer scrolls clear of the bar.

**The list of tabs** sits on the window's frame: the page slides over to make room. When it is hidden, moving the pointer to the window's left edge brings it out for a moment. Drag tabs to reorder them, drag the list's right edge to resize it, click the speaker to silence a tab. Pinned tabs are the icons on top, the same in every window; closing one puts it back to where it was pinned. A tab from last time loads when you first look at it.

**Links** show where they go in the page's corner while the pointer is on them.

**Private windows** have cookies of their own, gone when the window closes, and leave out history, search suggestions, closed tabs and saving passwords.

**Settings › General** has the default browser, the search engine, what opens at the start, and importing bookmarks from Chrome, Safari or an exported file.

## Developer Mode

Off until you turn it on, in Settings › Developer or by typing "developer" in the bar. Brauser offers it once, the first time you open a page on this computer.

- **Localhost stands out.** Pages on this computer (`localhost`, `*.localhost`, `127.0.0.1`, `[::1]`) are orange in the address bar and the list of tabs, with their port as a badge. The bar turns orange while you type, too.
- **Develop menu.** Web Inspector (⌥⌘ I), console (⌥⌘ J), pick an element (⌥⌘ C), reload ignoring the cache (⇧⌘ R), clear this site's data, and page sizes of an iPhone and an iPad.
- **Start page.** Lists the web servers running on this Mac. Brauser only knocks on the usual ports while that page is open, and asks each server for its page once.
- **JSON** shows as a tree that folds, with numbers exactly as they were sent.

A page on this computer that isn't up yet opens by itself once its server starts; that works without Developer Mode.

The inspector, muting and the "Print" button of a page use WebKit calls that aren't public. Each is looked up before it is used, so one that disappears takes only its own feature with it. None of them are in the iPhone app.

## Passwords and passkeys

Brauser has its own password manager; it doesn't run browser extensions.

- **Filling.** Click a sign-in field and the saved logins for that site show in a small menu under it (arrow keys and Return work too). Picking one asks for Touch ID (or the Mac's password), then fills the account and password. One check covers the next five minutes; sleep or a locked screen ends it. Logins saved on `accounts.example.com` are offered across `example.com`.
- **Saving.** After you sign in, a card above the bar asks **Save** / **Not Now** / **Never for This Site**, or **Update** when the password changed. Two-step sign-ins (account first, password on the next page) are put together.
- **New passwords.** On sign-up and change-password fields the menu offers **Use Strong Password** (Safari-style, `abcdef-ghijk2-mnopQr`).
- **Passkeys.** Brauser is the passkey authenticator itself: `Passkeys.js` answers `navigator.credentials.create/get` and Brauser makes and uses ES256 keys after Touch ID. Brauser builds the signed client data from the page's real origin (from WebKit, not the page), and only for an RP ID that belongs to that page. Sites that offer passkeys in the sign-in field (`mediation: "conditional"`) get them in the same menu as passwords; a "Sign in with a passkey" button asks directly, with a card when there's more than one account. Passkeys are kept on this Mac only (no sync, so sites see them as not backed up) and use "none" attestation.
- **Settings › Passwords** (⌘ ,) lists everything, shows or copies a password after Touch ID (the clipboard clears after a minute), deletes, and imports CSV exports from Chrome, Safari / Passwords, 1Password, Bitwarden, Firefox and Edge.

Everything is in one file, `Application Support/Brauser/Passwords/vault` in the app's container, sealed with AES-GCM. Its key comes from a Secure Enclave key (in `vault-key`) and only this Mac's Secure Enclave can use it, so the two files are useless anywhere else. The page script (`Autofill.js`) runs in Brauser's own content world, so pages can't see or call it; it and passkeys work in the top frame only.

Debug builds take `-skipPasswordCheck YES` (no Touch ID, for automated tests), `-selfTestURL https://…` (loads a page and logs the sign-in fields found, the vault and the menu) and with it `-selfTestJS "…"` (runs that on the page; it may `await`) or `-selfTestAction inspector` (runs one of the bar's actions).

## Pages

- **Links.** ⌘-click or the middle button opens a link in a tab behind this one, with ⇧ in front. Links and scripts that open a new window get a tab beside the page, still tied to it, so "Sign in with…" windows work. Closing it goes back to the page it came from. Windows no click asked for are blocked.
- **Questions.** A page's messages, its camera and microphone requests, sites that ask for a name and password, and links to other apps show in the card above the bar, with the site's real name.
- **Errors.** A page that can't open says why and what to do. For a certificate that can't be trusted, **More…** offers to open it anyway, for that exact certificate until you quit. A page that crashes loads again by itself once.

## Downloads

A link to a file, or a page that hands one over, downloads it. A small pill above the bar shows it for a moment when it starts, finishes or fails; click the pill for the whole list. The list is also under the **Downloads** chip (Mac, once there is something in it), **More › Downloads** (iPhone) and ⌥⌘ L.

On the Mac files go to the Downloads folder; on the iPhone to Brauser's folder in the Files app. A file is written somewhere else first and moved when it is complete, and never replaces one that is there. Nothing opens by itself, and macOS checks a downloaded app before it first runs, as with any browser. A failed download starts again from the beginning. Quitting stops the ones that are running.


## Updates

A released copy keeps itself up to date with [Sparkle](https://sparkle-project.org). It looks at the
newest GitHub release shortly after launch and every four hours, downloads a new version in the
background, and installs it when you quit or when you say so. **Brauser › Check for Updates…** looks
now. Settings › Updates has the version and two switches: check automatically, and download and
install automatically. A copy built from source has nothing to update to and says so.

## Releasing

1. Change `MARKETING_VERSION` in `project.yml` and commit it as `Release X.Y.Z`.
2. Tag the commit `vX.Y.Z` and push the tag.

The release workflow (`.github/workflows/release.yml`) runs `scripts/release.sh` on a Mac runner. It
builds the app, signs it with the Developer ID certificate, has Apple notarize it, and publishes
three files to a GitHub Release:

| File | What it is for |
|---|---|
| `Brauser-X.Y.Z.dmg` | What people download and install |
| `Brauser-X.Y.Z-mac.zip` | What an installed copy downloads to update itself |
| `appcast.xml` | The feed an installed copy reads, at `releases/latest/download/appcast.xml` |

The release's notes list every commit since the release before (`scripts/release-notes.sh`), so **a
commit's first line is a line in the release notes**. An installed copy shows the same notes when it
offers the update.

The workflow reads these repository secrets:

| Secret | What it is |
|---|---|
| `MAC_CSC_LINK` | The Developer ID Application certificate, as a base64-encoded `.p12` |
| `MAC_CSC_KEY_PASSWORD` | The password of that `.p12` |
| `APPLE_ID`, `APPLE_APP_SPECIFIC_PASSWORD`, `APPLE_TEAM_ID` | The Apple account that notarizes the app |
| `SPARKLE_PRIVATE_KEY` | The key updates are signed with; its public half is `SPARKLE_PUBLIC_KEY` in `project.yml` |

The same tag also sends the iPhone and iPad app to TestFlight (`scripts/testflight.sh`), when
these three secrets exist; without them that job is skipped:

| Secret | What it is |
|---|---|
| `ASC_KEY_ID`, `ASC_ISSUER_ID` | An App Store Connect API key's ID and issuer ID (Users and Access › Integrations) |
| `ASC_KEY_P8` | The contents of that key's `.p8` file |

Xcode signs with that key, so there is no certificate to export. The app has to exist in App Store
Connect first, with the bundle identifier `com.darasus.brauser.ios`: an upload cannot create it.

Without the signing secrets the Mac build is signed ad hoc: it runs, but it is not notarized and cannot
update itself. Without `SPARKLE_PRIVATE_KEY` no `appcast.xml` is published, so installed copies find
nothing.

`scripts/release.sh` runs the same way on your own Mac and writes to `release/`. With no settings it
makes an unsigned build, which is enough to try the packaging.

A build from source (Debug) is `com.darasus.brauser.debug`, with its own passwords, settings and list of downloads,
so it never touches the installed app's.

Do not change the bundle identifier (`com.darasus.brauser`) or lose the Sparkle key. An installed copy
only accepts an update with the same identifier, signed with the same key.

## Layout

The Mac app and the iPhone and iPad app are two targets in one project. `Shared` is compiled
into both; each app's own folder holds only its screens.

```
Shared/App           AppModel (one window), BrowserAction (what the bar and the menus can do)
Shared/AddressBar    BarModel (the open bar), Suggestions (what the typed text may mean), SuggestionList, BarPieces, CardView
Shared/Browser       BrowserModel (a window's tabs), Tab (owns a WKWebView), Address (what was typed: an address or a search)
Shared/Page          one page: PageScripts (setup and Brauser's scripts), PageDelegate (links, popups, permissions, sign-in), PageQuestion (dialogs), PageProblem (error pages), PageFind and Find.js, Zoom, PageWebView, WebKitExtras (calls that aren't public)
Shared/Library       History and Database (SQLite), Bookmarks, BookmarkImport, Pins, Session (windows of last time), ClearData, LibraryView
Shared/Developer     DevMode, LocalServers, DeviceSize, JSON.js
Shared/StartPage     the start page and its sites
Shared/Passwords     PasswordVault (logins, passkeys, Secure Enclave-wrapped file, CSV import), Autofill (menu, saving, passkey requests), WebAuthn, Autofill.js, Passkeys.js, AutofillMenuView, PasswordsSettings
Shared/Downloads     Downloads (the list and WebKit's download delegate), DownloadViews
Shared/Platform.swift  the few calls that differ between the Mac and the iPhone (clipboard, images)

Brauser/             macOS only: Windows (makes the windows), BrowserCommands (menus), RootView (the frame around the page), AddressBar, TabsSidebar, Developer (inspector, Develop menu), settings, Updates (Sparkle)
BrauserMobile/       iOS only: MobileRootView, MobileBar (the bottom bar), MobileSheets (tabs, history and bookmarks, passwords)
BrauserTests         run in the Mac app
```

What Brauser remembers is in `Application Support/Brauser` in the app's container: `history.sqlite`, `bookmarks.json`, `pins.json`, `session.json` and the password vault.

The Xcode project is generated from `project.yml` and isn't committed.

## Known gaps

- Sites can't ask for your location or send notifications: WebKit doesn't offer those to apps.
- No sync between devices, no browser extensions and no ad blocking.
- On the iPhone there are no private tabs yet, and Developer Mode is Mac only.
- Passwords can't be edited or added by hand in Settings yet, only saved while signing in or imported. Sign-in forms inside frames aren't filled.
