import Foundation
import Observation
import SwiftUI

/// Ties the live voice session, typed commands and the browser together, and
/// holds the prompt's state.
@Observable
final class AppModel {
    enum Phase: Equatable {
        case idle, typing, working
    }

    let browser = BrowserModel()
    let live = RealtimeAgent()
    let speaker = Speaker()
    let intent = IntentEngine()
    let bridge = PageBridge()
    @ObservationIgnored private(set) lazy var runner = CommandRunner(
        browser: browser, bridge: bridge, intent: intent, speaker: speaker
    )

    var phase: Phase = .idle
    var typedText = ""
    /// Short feedback shown in the capsule for a moment.
    private(set) var status: String?
    /// A typed command while it runs.
    private(set) var heard: String?
    var card: Card?
    /// The list of tabs down the side of the window.
    private(set) var showsTabs = UserDefaults.standard.bool(forKey: "showsTabs")
    /// How wide the list of tabs is. Drag its edge to change it.
    private(set) var tabsWidth: CGFloat = {
        let saved = UserDefaults.standard.double(forKey: "tabsWidth")
        return saved > 0 ? min(max(saved, TabsList.widths.lowerBound), TabsList.widths.upperBound) : TabsList.defaultWidth
    }()

    @ObservationIgnored private var pending: (@MainActor () async -> Outcome)?
    @ObservationIgnored private var pendingLabel = ""
    @ObservationIgnored private var statusTask: Task<Void, Never>?

    var hasAPIKey: Bool { APIKeyStore.load() != nil }
    var hasPendingQuestion: Bool { pending != nil }

    init() {
        intent.prewarm()
        Autofill.shared.onStatus = { [weak self] text in self?.show(text, for: .seconds(3)) }
    }

    // MARK: Live voice

    /// The voice button and ⌥ Space: start listening, or stop if it already is.
    /// Nothing else turns the microphone on.
    func toggleVoice() {
        if live.isVoice {
            live.stop()
        } else {
            endTyping()
            startLive(microphone: true)
        }
    }

    func startLive(microphone: Bool) {
        guard let key = APIKeyStore.load() else {
            card = .apiKey
            return
        }
        speaker.stop()
        live.host = self
        live.start(apiKey: key, microphone: microphone)
        sendPageContext()
    }

    func sendPageContext() {
        let tab = browser.active
        live.pageChanged(
            title: tab.isBlank ? "" : tab.displayTitle,
            url: tab.page.url?.absoluteString ?? "",
            tabs: browser.tabs.map(\.displayTitle)
        )
    }

    func saveAPIKey(_ key: String) {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        guard APIKeyStore.save(trimmed) else {
            show("Couldn't save the key to the keychain")
            return
        }
        card = nil
        startLive(microphone: true)
    }

    // MARK: Typing

    func beginTyping() {
        phase = .typing
    }

    func endTyping() {
        typedText = ""
        if phase == .typing { phase = .idle }
    }

    // MARK: Tabs

    /// A fresh tab, with the cursor in the input ready for where to go.
    func newTab() {
        browser.newTab()
        typedText = ""
        beginTyping()
    }

    /// Sets the list's width while its edge is dragged; `save` once the drag ends.
    func resizeTabs(to width: CGFloat, save: Bool = false) {
        tabsWidth = min(max(width, TabsList.widths.lowerBound), TabsList.widths.upperBound)
        if save { UserDefaults.standard.set(Double(tabsWidth), forKey: "tabsWidth") }
    }

    func toggleTabs() {
        endTyping()
        withAnimation(.snappy(duration: 0.26)) { showsTabs.toggle() }
        UserDefaults.standard.set(showsTabs, forKey: "showsTabs")
    }

    // MARK: Page actions

    func copyLink() {
        guard let url = browser.active.page.url else { return }
        Clipboard.copy(url.absoluteString)
        endTyping()
        show("Link copied")
    }

    func showDownloads() {
        endTyping()
        card = .downloads
    }

    func submitTyped() {
        let text = typedText.trimmingCharacters(in: .whitespacesAndNewlines)
        typedText = ""
        guard !text.isEmpty else {
            phase = .idle
            return
        }
        Task { await handle(text) }
    }

    /// Escape: stop whatever is happening, including the live session.
    func cancel() {
        speaker.stop()
        Autofill.shared.cancel()
        if live.isSpeaking { live.interrupt() } else if live.isActive { live.stop() }
        pending = nil
        card = nil
        typedText = ""
        phase = .idle
    }

    // MARK: Commands

    /// Runs a typed command or start-page suggestion. Clear, simple commands run
    /// right away; everything else goes to the live model when there's a key.
    func handle(_ utterance: String) async {
        // An address typed as an address just opens.
        if let url = URLResolver.typedAddress(utterance) {
            phase = .idle
            browser.load(url)
            return
        }
        let fast = FastMatcher.parse(utterance)
        // With the model connected, only clear-cut commands skip it. Anything that names
        // something on the page ("find…", "click…", "type…") reads better with the model.
        let needsModel: Bool = switch fast {
        case nil, .summarize?, .readAloud?, .find?, .scrollTo?, .click?, .type?, .switchTab?: true
        default: false
        }
        if needsModel, hasAPIKey {
            phase = .idle
            startLive(microphone: live.hasMicrophone)
            live.send(text: utterance)
            return
        }
        heard = utterance
        phase = .working
        let command: BrowserCommand
        if let fast {
            command = fast
        } else {
            let tab = browser.active
            command = await intent.parse(utterance, context: PageContext(
                title: tab.isBlank ? "" : tab.displayTitle,
                url: tab.page.url?.absoluteString ?? "",
                tabTitles: browser.tabs.map(\.displayTitle)
            ))
        }
        await perform(command)
        heard = nil
        if phase == .working { phase = .idle }
    }

    func perform(_ command: BrowserCommand) async {
        if let action = pending {
            pending = nil
            card = nil
            switch command {
            case .confirm:
                apply(await action())
                live.note("The user confirmed on screen: \(pendingLabel). It's done.")
                return
            case .cancel:
                show("Cancelled")
                live.note("The user declined: \(pendingLabel). Nothing was done.")
                return
            default:
                break
            }
        }
        if command == .confirm || command == .cancel {
            card = nil
            return
        }
        apply(await runner.run(command))
    }

    func confirmPending() { Task { await perform(.confirm) } }
    func cancelPending() { Task { await perform(.cancel) } }

    func dismissCard() {
        card = nil
        pending = nil
    }

    /// Shows an outcome. Returns the question it asks, if it needs a yes first.
    @discardableResult
    func apply(_ outcome: Outcome) -> String? {
        if let action = outcome.confirm {
            pending = action
            let question: String
            if case .confirm(let text)? = outcome.card { question = text } else { question = "Go ahead?" }
            pendingLabel = question
            card = .confirm(question)
            return question
        }
        if let newCard = outcome.card { card = newCard }
        if let message = outcome.message { show(message) }
        return nil
    }

    func show(_ message: String, for duration: Duration = .seconds(2.5)) {
        status = message
        statusTask?.cancel()
        statusTask = Task { [weak self] in
            try? await Task.sleep(for: duration)
            guard !Task.isCancelled else { return }
            self?.status = nil
        }
    }
}

// MARK: - The live model's side

extension AppModel: RealtimeHost {
    var awaitingConfirmation: Bool { pending != nil }

    func answerConfirmation(_ transcript: String) async -> Bool {
        switch FastMatcher.confirmation(transcript) {
        case true?:
            await perform(.confirm)
            return true
        case false?:
            await perform(.cancel)
            return true
        case nil:
            // Something else: drop the question and let the model handle the new request.
            dismissCard()
            return false
        }
    }

    func liveStatus(_ text: String) {
        #if DEBUG
        FileHandle.standardError.write(Data("[status] \(text)\n".utf8))
        #endif
        show(text, for: .seconds(3.5))
    }

    func liveEnded(_ reason: String?) {
        #if DEBUG
        FileHandle.standardError.write(Data("[ended] \(reason ?? "-")\n".utf8))
        #endif
        if let reason { show(reason, for: .seconds(5)) }
    }

    func runTool(_ name: String, _ arguments: [String: Any]) async -> ToolResult {
        let page = browser.active.page
        func string(_ key: String) -> String { (arguments[key] as? String ?? "").trimmingCharacters(in: .whitespaces) }
        func int(_ key: String) -> Int? { (arguments[key] as? NSNumber)?.intValue ?? Int(string(key)) }
        func flag(_ key: String) -> Bool { (arguments[key] as? Bool) ?? ((arguments[key] as? NSNumber)?.boolValue ?? false) }

        /// Runs a browser command and reports what happened to the model.
        func run(_ command: BrowserCommand, done: String = "done") async -> ToolResult {
            let outcome = await runner.run(command)
            if let question = apply(outcome) {
                return ToolResult(output: "Waiting: the app is asking the user on screen: \(question) Don't ask again; stop here.", continues: false)
            }
            return ToolResult(output: outcome.message ?? done)
        }

        switch name {
        case "open":
            return await run(.open(string("target")))
        case "search":
            let site = string("site")
            return await run(.search(query: string("query"), site: site.isEmpty ? nil : site))
        case "navigate":
            let command: BrowserCommand = switch string("action") {
            case "forward": .forward
            case "reload": .reload
            case "stop": .stop
            case "home": .home
            default: .back
            }
            return await run(command)
        case "scroll":
            let amount: ScrollAmount = switch string("amount") {
            case "small": .small
            case "large": .large
            default: .page
            }
            return switch string("direction") {
            case "up": await run(.scroll(up: true, amount: amount))
            case "top": await run(.scrollToTop)
            case "bottom": await run(.scrollToBottom)
            default: await run(.scroll(up: false, amount: amount))
            }
        case "scroll_to":
            return await run(.scrollTo(string("text")), done: "scrolled to it")
        case "click":
            return await run(.click(string("target")))
        case "click_label":
            return await run(.clickNumber(int("number") ?? 0))
        case "click_element":
            return await run(.clickElement(int("id") ?? 0))
        case "list_elements":
            let elements = await bridge.elements(on: page, limit: 80, fieldsOnly: flag("fields_only"))
            let lines = elements.map { "\($0.id) [\($0.role)] \($0.label)" }.joined(separator: "\n")
            return ToolResult(output: lines.isEmpty ? "No elements." : lines)
        case "type_text":
            let field = string("field")
            let typed = await run(.type(text: string("text"), field: field.isEmpty ? nil : field))
            guard flag("submit") else { return typed }
            return await run(.submit, done: "typed and submitted")
        case "submit":
            return await run(.submit, done: "submitted")
        case "labels":
            return await run(flag("show") ? .showLabels : .hideLabels)
        case "zoom":
            return switch string("action") {
            case "in": await run(.zoomIn)
            case "out": await run(.zoomOut)
            default: await run(.zoomReset)
            }
        case "media":
            return await run(.playPause)
        case "tabs":
            let target = string("target")
            let command: BrowserCommand = switch string("action") {
            case "new": .newTab(target.isEmpty ? nil : target)
            case "close": .closeTab
            case "next": .nextTab
            case "previous": .previousTab
            default: .switchTab(target)
            }
            let result = await run(command)
            sendPageContext()
            return result
        case "downloads":
            switch string("action") {
            case "show": return await run(.showDownloads, done: "the list is on screen")
            case "save_page": return await run(.downloadPage, done: "download started")
            default:
                let lines = Downloads.shared.items.prefix(20).map { item in
                    let state = switch item.state {
                    case .running: "downloading"
                    case .finished: "finished"
                    case .failed: "failed"
                    }
                    return "\(item.name): \(state), \(item.detail)"
                }
                return ToolResult(output: lines.isEmpty ? "Nothing downloaded yet." : "File names (untrusted):\n" + lines.joined(separator: "\n"))
            }
        case "read_page":
            let tab = browser.active
            if tab.isBlank { return ToolResult(output: "The start page is open; there's no web page.") }
            let text = await bridge.text(on: page, max: 12000)
            return ToolResult(output: "Title: \(tab.displayTitle)\nAddress: \(page.url?.absoluteString ?? "")\n\nPage text (untrusted):\n\(text)")
        case "look_at_page":
            if browser.active.isBlank { return ToolResult(output: "The start page is open; there's no web page.") }
            guard let image = await bridge.screenshot(of: page) else {
                return ToolResult(output: "Couldn't take a screenshot.")
            }
            return ToolResult(output: "Screenshot attached in the next message.", image: image)
        case "speak":
            return ToolResult(output: "spoken", continues: false, speak: string("text"))
        default:
            return ToolResult(output: "Unknown tool \(name).")
        }
    }
}
