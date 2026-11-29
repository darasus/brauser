# Brauser

A voice-first macOS browser. One full-screen page, one floating Liquid Glass prompt.
Talk to it and it navigates, searches and works the page for you, silently. It only speaks when you ask it something.

Voice runs on OpenAI's Realtime API (`gpt-realtime-2.1`) over a WebSocket: it hears you, calls browser tools, and can look at a screenshot of the page.
Pages render in WebKit. Simple typed commands ("back", "scroll down", "open github") run locally without the model.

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

Needs macOS 26+, Xcode 26+ and an OpenAI API key. The first ⌥ Space asks for the key and stores it in the keychain (or set `OPENAI_API_KEY` when running from Xcode). Without a key, typed commands still work: built-in phrases run directly and anything else goes to Apple Intelligence or becomes a web search.

Optional user defaults: `realtimeModel` (e.g. `gpt-realtime-2.1-mini`), `realtimeVoice` (default `marin`).

Pass `--args -startWindowed YES` to `open` to skip the automatic full screen.

## Use

| Key | Does |
|---|---|
| ⌥ (tap on its own) or ⌥ Space | Start / stop listening (stops by itself after 2 minutes of quiet) |
| Click the capsule or ⌘ L | Type; also shows Share, Copy Link, Open in Safari, New Tab, Tabs |
| Esc | Stop it talking, or stop listening |
| ⌘ / | What can I say? |

Talk normally: “open the verge”, “search youtube for lofi and play the first one”, “scroll to the reviews”,
“what's this page about?”, “what do you see?”, “open wikipedia in a new tab”, “pause the video”.

How it behaves:
- It acts without talking. A short status ("Done", "No results") shows in the capsule.
- It speaks only when you ask a question or ask it to explain, describe or read something, and keeps it to a sentence or two.
- While it talks, start speaking to cut it off.
- Clicking anything that looks like buying, sending or deleting, and submitting a form that isn't a search, asks “yes / no” first. The app checks your answer itself; the model can't confirm on your behalf.

## Layout

```
Brauser/App          BrauserApp, RootView (Arc-style frame), AppModel (prompt state), CommandRunner, OptionTap
Brauser/Browser      tabs (WebPage per tab), URL resolution for spoken site names
Brauser/Prompt       GlassPrompt (the one capsule, ⌥ key, action chips), CardView (summary / confirm / help / API key)
Brauser/Realtime     RealtimeAgent (session, tools loop, speak), RealtimeSocket, RealtimeAudio (mic + playback, echo cancelled), BrowserTools, APIKeyStore
Brauser/Voice        Speaker (Mac voice fallback)
Brauser/Intent       BrowserCommand, FastMatcher (rules), IntentEngine (Foundation Models)
Brauser/PageControl  PageAgent.js (runs in its own content world), PageBridge
Brauser/StartPage    mesh-gradient start page
BrauserTests         FastMatcher, URLResolver, fallback, tool schema tests
```

The Xcode project is generated from `project.yml` and isn't committed.

## Known gaps

- Pages that open new windows with `window.open` stay in the current page; links with `target=_blank` open in place.
- Speaking costs money per minute of audio. The session closes after 2 minutes of quiet; ⌥ Space reconnects.
- The instant typed-phrase matcher is English; everything else, in any language, goes to the model.
- No history, bookmarks, downloads or settings UI yet.
