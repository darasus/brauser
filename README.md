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
and a small pill with the site's name while you read. Tap the input to type;
a row above it has **Tabs**, **New Tab** and **More** (back, forward, reload, copy link, downloads,
passwords). Tabs open as a sheet: tap one to go to it, swipe to close it. Saved passwords
and passkeys work as on the Mac, behind Face ID. The iOS Simulator has no Secure Enclave, so there
the vault key is an ordinary file.

## Use

| Key | Does |
|---|---|
| Click the bar or ⌘ L | Type an address or a search; also shows Copy Link, New Tab, Tabs |
| Tabs chip or ⌘ S | Show / hide the list of tabs down the left side |
| Drag the list's right edge | Make the list of tabs wider or narrower (double-click for the usual width) |
| Esc | Close what is open above the bar |
| ⌥⌘ L | Downloads |

While you read, the page blurs and fades into its own colour under the input, as in Safari on iPhone: a small page script reads the colour at the bottom of what's showing, so a dark footer gets a dark fade.
Scrolling down reshapes the input into a small pill with the site's name; scrolling up, reaching the top, or opening a page brings it back. It stays small at the end of a page. Click the pill to type.
The page keeps 84 points free at its end, so a site's footer scrolls clear of the input. That uses `WKWebView.obscuredContentInsets`.

The list of tabs sits on the window's frame, like Dia's: the page slides over to make room and the input stays centred over the page. Click a tab to switch, the × that appears under the pointer to close it, **New Tab** at the top to add one; right-click for Close Other Tabs and Copy Link. Each row shows the site's icon (read from the page) or a spinner while it loads. Whether the list is open is remembered.

## Passwords and passkeys

Brauser has its own password manager; it doesn't run browser extensions.

- **Filling.** Click a sign-in field and the saved logins for that site show in a small menu under it (arrow keys and Return work too). Picking one asks for Touch ID (or the Mac's password), then fills the account and password. One check covers the next five minutes; sleep or a locked screen ends it. Logins saved on `accounts.example.com` are offered across `example.com`.
- **Saving.** After you sign in, a card above the prompt asks **Save** / **Not Now** / **Never for This Site**, or **Update** when the password changed. Two-step sign-ins (account first, password on the next page) are put together.
- **New passwords.** On sign-up and change-password fields the menu offers **Use Strong Password** (Safari-style, `abcdef-ghijk2-mnopQr`).
- **Passkeys.** Brauser is the passkey authenticator itself: `Passkeys.js` answers `navigator.credentials.create/get` and Brauser makes and uses ES256 keys after Touch ID. Brauser builds the signed client data from the page's real origin (from WebKit, not the page), and only for an RP ID that belongs to that page. Sites that offer passkeys in the sign-in field (`mediation: "conditional"`) get them in the same menu as passwords; a "Sign in with a passkey" button asks directly, with a card when there's more than one account. Passkeys are kept on this Mac only (no sync, so sites see them as not backed up) and use "none" attestation.
- **Settings › Passwords** (⌘ ,) lists everything, shows or copies a password after Touch ID (the clipboard clears after a minute), deletes, and imports CSV exports from Chrome, Safari / Passwords, 1Password, Bitwarden, Firefox and Edge.

Everything is in one file, `Application Support/Brauser/Passwords/vault` in the app's container, sealed with AES-GCM. Its key comes from a Secure Enclave key (in `vault-key`) and only this Mac's Secure Enclave can use it, so the two files are useless anywhere else. The page script (`Autofill.js`) runs in Brauser's own content world, so pages can't see or call it; it and passkeys work in the top frame only.

Debug builds take `-skipPasswordCheck YES` (no Touch ID, for automated tests), `-selfTestURL https://…` (loads a page and logs the sign-in fields found, the vault and the menu) and with it `-selfTestJS "…"` (runs that on the page; it may `await`).

## Pages

- **Links.** ⌘-click or the middle button opens a link in a tab behind this one, with ⇧ in front. Links and scripts that open a new window get a tab beside the page, still tied to it, so "Sign in with…" windows work. Closing it goes back to the page it came from. Windows no click asked for are blocked.
- **Questions.** A page's messages, its camera and microphone requests, sites that ask for a name and password, and links to other apps show in the card above the bar, with the site's real name.
- **Errors.** A page that can't open says why and what to do. For a certificate that can't be trusted, **More…** offers to open it anyway, for that exact certificate until you quit. A page that crashes loads again by itself once.

## Downloads

A link to a file, or a page that hands one over, downloads it. A small pill above the input shows it for a moment when it starts, finishes or fails; click the pill for the whole list. The list is also under the **Downloads** chip (Mac, once there is something in it), **More › Downloads** (iPhone) and ⌥⌘ L.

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
Shared/App           AppModel (one window: the address bar's state and its tabs)
Shared/Browser       tabs (Tab owns a WKWebView), Address (what was typed: an address or a search)
Shared/Prompt        PromptPieces (what the bar shows, chips, the fade under it), CardView
Shared/Page          one page: PageScripts (setup and Brauser's scripts), PageDelegate (links, popups, permissions, sign-in), PageQuestion (dialogs), PageProblem (error pages), PageWebView
Shared/StartPage     mesh-gradient start page
Shared/Passwords     PasswordVault (logins, passkeys, Secure Enclave-wrapped file, CSV import), Autofill (menu, saving, passkey requests), WebAuthn, Autofill.js, Passkeys.js, AutofillMenuView, PasswordsSettings
Shared/Downloads     Downloads (the list and WebKit's download delegate), DownloadViews
Shared/Platform.swift  the few calls that differ between the Mac and the iPhone (clipboard, images)

Brauser/             macOS only: BrauserApp (menus), RootView (Arc-style frame), GlassPrompt (the capsule), TabsSidebar, Updates (Sparkle)
BrauserMobile/       iOS only: MobileRootView (page and start page), MobilePrompt (the bottom bar), MobileSheets (tabs, passwords)
BrauserTests         addresses, vault, site matching, WebAuthn, download tests (run in the Mac app)
```

The Xcode project is generated from `project.yml` and isn't committed.

## Known gaps

- Sites can't ask for your location or send notifications: WebKit doesn't offer those to apps.
- No history or bookmarks yet.
- Passwords can't be edited or added by hand in Settings yet, only saved while signing in or imported. Sign-in forms inside frames aren't filled.
