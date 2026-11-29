# Brauser

A voice-first macOS browser. One full-screen page, one floating Liquid Glass prompt.
Speak (or type) and Brauser navigates, searches, and works the page for you.
Everything runs on the Mac: WebKit for pages, `SpeechAnalyzer` for speech, Foundation Models for understanding.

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

Needs macOS 26+ and Xcode 26+. Free-form commands and summaries need Apple Intelligence; without it, the built-in phrases still work and anything else becomes a web search.

Pass `--args -startWindowed YES` to `open` to skip the automatic full screen.

## Use

| Key | Does |
|---|---|
| ⌥ Space | Talk (stops by itself after a pause) |
| ⌘ L | Type a command |
| Esc | Cancel |
| ⌘ / | What can I say? |

Things to say: “open github”, “search youtube for lofi”, “scroll down a bit”, “click sign in”,
“show numbers” then “seven”, “type hello into search”, “submit”, “summarize this page”, “read it aloud”,
“new tab with wikipedia”, “zoom in”, “pause video”.

Clicking anything that looks like buying, sending or deleting, and every form submit, asks “yes / no” first.

## Layout

```
Brauser/App          BrauserApp, RootView, AppModel (prompt state), CommandRunner
Brauser/Browser      tabs (WebPage per tab), URL resolution for spoken site names
Brauser/Prompt       GlassPrompt (capsule + mic + tab badge), CardView (summary / confirm / help)
Brauser/Voice        VoiceInput (SpeechAnalyzer + AVAudioEngine), Speaker
Brauser/Intent       BrowserCommand, FastMatcher (rules), IntentEngine (Foundation Models)
Brauser/PageControl  PageAgent.js (runs in its own content world), PageBridge
Brauser/StartPage    mesh-gradient start page
BrauserTests         FastMatcher, URLResolver, fallback tests
```

The Xcode project is generated from `project.yml` and isn't committed.

## Known gaps

- Pages that open new windows with `window.open` stay in the current page; links with `target=_blank` open in place.
- Voice works in any language `SpeechTranscriber` supports; the instant phrase matcher is English, other languages go through the model.
- No history, bookmarks, downloads or settings UI yet. The speech language can be overridden with the `speechLocale` user default.
