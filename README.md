# Brauser

A voice-first macOS browser. One full-screen page, one floating Liquid Glass prompt.
Talk to it and it navigates, searches and works the page for you, silently. It only speaks when you ask it something.

Voice runs on OpenAI's Realtime API (`gpt-realtime-2.1`) over a WebSocket: it hears you, calls browser tools, and can look at a screenshot of the page.
Pages render in WebKit. Simple typed commands ("back", "scroll down", "open github") run locally without the model. A typed address just opens. Anything else you type goes to the model for one answer; the microphone only comes on from the voice button or ⌥ Space.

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

Needs macOS 26+ (iOS 26+ for the iPhone app), Xcode 26+ and an OpenAI API key. The first time you start voice it asks for the key and stores it in the keychain (or set `OPENAI_API_KEY` when running from Xcode). Without a key, typed commands still work: built-in phrases run directly and anything else goes to Apple Intelligence or becomes a web search.

Optional user defaults: `realtimeModel` (e.g. `gpt-realtime-2.1-mini`), `realtimeVoice` (default `marin`).

Brauser opens as a normal window. Say or type "full screen" (or press ⌃⌘F) to go full screen; `--args -startFullScreen YES` opens it that way.

## On the iPhone and iPad

```bash
xcodebuild -project Brauser.xcodeproj -scheme BrauserMobile -destination 'generic/platform=iOS Simulator' -derivedDataPath build/DD build
```

Or pick the **BrauserMobile** scheme in Xcode and run it on a simulator or a device. It is the same
browser under a phone's screens: the page edge to edge, a glass input bar at the bottom with the
voice button beside it, and a small pill with the site's name while you read. Tap the input to type;
a row above it has **Tabs**, **New Tab** and **More** (back, forward, reload, copy link, passwords,
the OpenAI key, help). Tabs open as a sheet: tap one to go to it, swipe to close it. Saved passwords
and passkeys work as on the Mac, behind Face ID. The iOS Simulator has no Secure Enclave, so there
the vault key is an ordinary file.

## Use

| Key | Does |
|---|---|
| Microphone button beside the input, or ⌥ Space | Start listening; the button turns into a red stop button, which stops it (it also stops by itself after 2 minutes of quiet) |
| Click the capsule or ⌘ L | Type; also shows Copy Link, New Tab, Tabs |
| Tabs chip or ⌘ S | Show / hide the list of tabs down the left side |
| Drag the list's right edge | Make the list of tabs wider or narrower (double-click for the usual width) |
| Esc | Stop it talking, or stop listening |
| ⌥⌘ L | Downloads |
| ⌘ / | What can I say? |

While you read, the page blurs and fades into its own colour under the input, as in Safari on iPhone: a small page script reads the colour at the bottom of what's showing, so a dark footer gets a dark fade.
Scrolling down reshapes the input into a small pill with the site's name; scrolling up, reaching the top, or opening a page brings it back. It stays small at the end of a page. Click the pill to type.
The page keeps 84 points free at its end, so a site's footer scrolls clear of the input. That uses `WKWebView.obscuredContentInsets`, reached through `WebPage`'s stored web view by reflection (`Tab.reserveBottomSpace`); if a WebKit update renames that property, pages end under the input again and nothing else breaks.

The list of tabs sits on the window's frame, like Dia's: the page slides over to make room and the input stays centred over the page. Click a tab to switch, the × that appears under the pointer to close it, **New Tab** at the top to add one; right-click for Close Other Tabs and Copy Link. Each row shows the site's icon (read from the page) or a spinner while it loads. Whether the list is open is remembered.

Talk normally: “open the verge”, “search youtube for lofi and play the first one”, “scroll to the reviews”,
“what's this page about?”, “what do you see?”, “open wikipedia in a new tab”, “pause the video”.

How it behaves:
- It acts without talking. A short status ("Done", "No results") shows in the capsule.
- It speaks only when you ask a question or ask it to explain, describe or read something, and keeps it to a sentence or two.
- While it talks, start speaking to cut it off.
- Clicking anything that looks like buying, sending or deleting, and submitting a form that isn't a search, asks “yes / no” first. The app checks your answer itself; the model can't confirm on your behalf.

## Passwords and passkeys

Brauser has its own password manager; it doesn't run browser extensions.

- **Filling.** Click a sign-in field and the saved logins for that site show in a small menu under it (arrow keys and Return work too). Picking one asks for Touch ID (or the Mac's password), then fills the account and password. One check covers the next five minutes; sleep or a locked screen ends it. Logins saved on `accounts.example.com` are offered across `example.com`.
- **Saving.** After you sign in, a card above the prompt asks **Save** / **Not Now** / **Never for This Site**, or **Update** when the password changed. Two-step sign-ins (account first, password on the next page) are put together.
- **New passwords.** On sign-up and change-password fields the menu offers **Use Strong Password** (Safari-style, `abcdef-ghijk2-mnopQr`).
- **Passkeys.** Brauser is the passkey authenticator itself: `Passkeys.js` answers `navigator.credentials.create/get` and Brauser makes and uses ES256 keys after Touch ID. Brauser builds the signed client data from the page's real origin (from WebKit, not the page), and only for an RP ID that belongs to that page. Sites that offer passkeys in the sign-in field (`mediation: "conditional"`) get them in the same menu as passwords; a "Sign in with a passkey" button asks directly, with a card when there's more than one account. Passkeys are kept on this Mac only (no sync, so sites see them as not backed up) and use "none" attestation.
- **Settings › Passwords** (⌘ ,) lists everything, shows or copies a password after Touch ID (the clipboard clears after a minute), deletes, and imports CSV exports from Chrome, Safari / Passwords, 1Password, Bitwarden, Firefox and Edge.

Everything is in one file, `Application Support/Brauser/Passwords/vault` in the app's container, sealed with AES-GCM. Its key comes from a Secure Enclave key (in `vault-key`) and only this Mac's Secure Enclave can use it, so the two files are useless anywhere else. The page script (`Autofill.js`) runs in Brauser's own content world, so pages can't see or call it; it and passkeys work in the top frame only.

Debug builds take `-skipPasswordCheck YES` (no Touch ID, for automated tests), `-selfTestURL https://…` (loads a page and logs the sign-in fields found, the vault and the menu) and with it `-selfTestJS "…"` (runs that on the page; it may `await`).

## Downloads

A link to a file, or a page that hands one over, downloads it. A small pill above the input shows it for a moment when it starts, finishes or fails; click the pill for the whole list. The list is also under the **Downloads** chip (Mac, once there is something in it), **More › Downloads** (iPhone), ⌥⌘ L, or "show my downloads". "Download this" saves the page or file that is open, such as a PDF.

On the Mac files go to the Downloads folder; on the iPhone to Brauser's folder in the Files app. A file is written somewhere else first and moved when it is complete, and never replaces one that is there. Nothing opens by itself, and macOS checks a downloaded app before it first runs, as with any browser. A failed download starts again from the beginning. Quitting stops the ones that are running.

`WebPage` can answer "download this" but doesn't hand over the download that follows, so `DownloadCatcher` stands in front of its navigation delegate, reached by reflection (`Tab.webView`). The test `aPageCanSaveAFile` goes the whole way through WebKit and fails if an update closes that way.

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
Shared/App           AppModel (prompt state, typed commands, voice), CommandRunner
Shared/Browser       tabs (WebPage per tab), URL resolution for spoken site names
Shared/Prompt        PromptPieces (what the input shows, the voice button, chips, the fade under it), CardView (summary / confirm / help / API key)
Shared/Realtime      RealtimeAgent (session, tools loop, speak), RealtimeSocket, RealtimeAudio (mic + playback, echo cancelled), BrowserTools, APIKeyStore
Shared/Voice         Speaker (system voice fallback)
Shared/Intent        BrowserCommand, FastMatcher (rules), IntentEngine (Foundation Models)
Shared/PageControl   PageAgent.js (runs in its own content world), PageBridge
Shared/StartPage     mesh-gradient start page
Shared/Passwords     PasswordVault (logins, passkeys, Secure Enclave-wrapped file, CSV import), Autofill (menu, saving, passkey requests), WebAuthn, Autofill.js, Passkeys.js, AutofillMenuView, PasswordsSettings
Shared/Downloads     Downloads (the list and WebKit's download delegate), PageNavigation (what is a download, DownloadCatcher), DownloadViews
Shared/Platform.swift  the few calls that differ between the Mac and the iPhone (clipboard, images)

Brauser/             macOS only: BrauserApp (menus), RootView (Arc-style frame), GlassPrompt (the capsule), TabsSidebar, Updates (Sparkle)
BrauserMobile/       iOS only: MobileRootView (page and start page), MobilePrompt (the bottom bar), MobileSheets (tabs, passwords)
BrauserTests         FastMatcher, URLResolver, fallback, tool schema, vault, site matching, WebAuthn, download tests (run in the Mac app)
```

The Xcode project is generated from `project.yml` and isn't committed.

## Known gaps

- Pages that open new windows with `window.open` stay in the current page; links with `target=_blank` open in place.
- Speaking costs money per minute of audio. The session closes after 2 minutes of quiet; ⌥ Space reconnects.
- The instant typed-phrase matcher is English; everything else, in any language, goes to the model.
- No history or bookmarks yet.
- Passwords can't be edited or added by hand in Settings yet, only saved while signing in or imported. Sign-in forms inside frames aren't filled.
