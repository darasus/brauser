#if os(macOS)
import AppKit
#endif
import Foundation
import WebKit

/// A glass card shown above the prompt.
enum Card: Equatable {
    case summary(title: String, text: String)
    case confirm(String)
    case apiKey
    case help
    case downloads
    case notice(String)
}

/// What happened after a command ran.
struct Outcome {
    var message: String?
    var card: Card?
    /// When set, the command needs a yes first; this runs it.
    var confirm: (@MainActor () async -> Outcome)?

    static func say(_ message: String) -> Outcome { Outcome(message: message) }
    static let none = Outcome()
}

/// Runs a `BrowserCommand` against the active tab.
final class CommandRunner {
    let browser: BrowserModel
    let bridge: PageBridge
    let intent: IntentEngine
    let speaker: Speaker
    private var lastSummary: String?

    /// Labels that likely spend money, send something, or can't be undone.
    static let riskyWords = [
        "buy", "pay", "purchase", "checkout", "check out", "place order", "order now", "subscribe",
        "delete", "remove", "send", "post", "publish", "submit", "confirm", "transfer", "book now",
        "koop", "betaal", "bestel", "verwijder", "verstuur", "купить", "оплат", "удалить", "отправить",
    ]

    init(browser: BrowserModel, bridge: PageBridge, intent: IntentEngine, speaker: Speaker) {
        self.browser = browser
        self.bridge = bridge
        self.intent = intent
        self.speaker = speaker
    }

    private var page: WebPage { browser.active.page }

    func run(_ command: BrowserCommand) async -> Outcome {
        switch command {
        case .open(let target):
            guard let url = URLResolver.url(for: target) else {
                return await run(.search(query: target, site: nil))
            }
            browser.load(url)
            return .say("Opening \(url.host() ?? target)")

        case .search(let query, let site):
            browser.load(URLResolver.searchURL(query: query, site: site))
            return .say(site.map { "Searching \($0) for “\(query)”" } ?? "Searching for “\(query)”")

        case .back:
            return browser.back() ? .none : .say("Nothing to go back to")
        case .forward:
            return browser.forward() ? .none : .say("Nothing to go forward to")
        case .reload:
            browser.reload()
            return .none
        case .stop:
            browser.stop()
            speaker.stop()
            return .none
        case .home:
            browser.goHome()
            return .none

        case .scroll(let up, let amount):
            await bridge.scroll(by: (up ? -1 : 1) * amount.viewportFraction, on: page)
            return .none
        case .scrollToTop:
            await bridge.scrollToEdge(bottom: false, on: page)
            return .none
        case .scrollToBottom:
            await bridge.scrollToEdge(bottom: true, on: page)
            return .none
        case .scrollTo(let text), .find(let text):
            return await bridge.find(text, on: page) ? .none : .say("Couldn't find “\(text)” on this page")

        case .click(let target):
            guard let element = await resolve(target) else {
                return .say("Couldn't find “\(target)”")
            }
            return await guarded(element.label) { [self] in
                _ = await bridge.click(element.id, on: page)
                return .say("Clicked “\(element.label.isEmpty ? target : element.label)”")
            }

        case .clickElement(let id):
            guard let element = await bridge.describe(id, on: page) else {
                return .say("That element is gone")
            }
            return await guarded(element.label) { [self] in
                _ = await bridge.click(element.id, on: page)
                return .say("Clicked “\(element.label)”")
            }

        case .clickNumber(let n):
            if !browser.active.labelsShown {
                _ = await bridge.showLabels(on: page)
                browser.active.labelsShown = true
            }
            guard let element = await bridge.labelInfo(n, on: page) else {
                return .say("There's no label \(n)")
            }
            return await guarded(element.label) { [self] in
                _ = await bridge.click(element.id, on: page)
                await bridge.hideLabels(on: page)
                browser.active.labelsShown = false
                return .say("Clicked \(n): “\(element.label)”")
            }

        case .type(let text, let field):
            let element: PageElement?
            if let field, !field.isEmpty {
                element = await resolve(field, fieldsOnly: true)
            } else {
                element = await bridge.defaultField(on: page)
            }
            guard let element else { return .say("No text field to type into") }
            _ = await bridge.fill(element.id, text: text, on: page)
            return .say("Typed “\(text)”")

        case .submit:
            if await bridge.isSearchField(nil, on: page) {
                return await bridge.submit(nil, on: page) ? .none : .say("Nothing to submit")
            }
            return Outcome(card: .confirm("Submit this form?"), confirm: { [self] in
                await bridge.submit(nil, on: page) ? .none : .say("Nothing to submit")
            })

        case .zoomIn:
            let z = await bridge.zoom(0.15, on: page)
            return .say("Zoom \(Int((z * 100).rounded()))%")
        case .zoomOut:
            let z = await bridge.zoom(-0.15, on: page)
            return .say("Zoom \(Int((z * 100).rounded()))%")
        case .zoomReset:
            _ = await bridge.zoom(0, on: page)
            return .say("Zoom 100%")

        case .showLabels:
            let count = await bridge.showLabels(on: page)
            browser.active.labelsShown = count > 0
            return .say(count > 0 ? "Say a number to click it" : "Nothing to label here")
        case .hideLabels:
            await bridge.hideLabels(on: page)
            browser.active.labelsShown = false
            return .none

        case .playPause:
            return switch await bridge.playPause(on: page) {
            case "paused": .say("Paused")
            case "playing": .say("Playing")
            default: .say("No video or audio here")
            }

        case .summarize:
            return await summarize()
        case .readAloud:
            var text = lastSummary ?? ""
            if text.isEmpty { text = await bridge.text(on: page, max: 4000) }
            guard !text.isEmpty else { return .say("Nothing to read") }
            speaker.speak(text)
            return .say("Reading…")
        case .stopReading:
            speaker.stop()
            return .none

        case .newTab(let target):
            browser.newTab(target.flatMap(URLResolver.url(for:)))
            return .none
        case .closeTab:
            browser.closeActiveTab()
            return .none
        case .nextTab:
            browser.nextTab()
            return .none
        case .previousTab:
            browser.previousTab()
            return .none
        case .switchTab(let name):
            guard let index = browser.tabIndex(matching: name) else { return .say("No tab matches “\(name)”") }
            browser.select(index)
            return .none

        case .showDownloads:
            return Outcome(card: .downloads)
        case .downloadPage:
            guard let url = page.url, let view = browser.active.webView, !browser.active.isBlank else {
                return .say("Nothing to download here")
            }
            Downloads.shared.start(URLRequest(url: url), in: view)
            return .none

        case .toggleFullScreen:
            #if os(macOS)
            NSApp.keyWindow?.toggleFullScreen(nil)
            #endif
            return .none
        case .help:
            return Outcome(card: .help)
        case .confirm, .cancel:
            return .none
        }
    }

    /// Clears per-page state when the user moves to another page.
    func pageChanged() { lastSummary = nil }

    // MARK: Helpers

    /// Runs `action` now, or asks first when the label looks risky.
    private func guarded(_ label: String, _ action: @escaping @MainActor () async -> Outcome) async -> Outcome {
        let lower = label.lowercased()
        if Self.riskyWords.contains(where: { lower.contains($0) }) {
            return Outcome(card: .confirm("Click “\(label)”?"), confirm: action)
        }
        return await action()
    }

    /// Finds the element the user means: fuzzy text match first, then the model.
    private func resolve(_ target: String, fieldsOnly: Bool = false) async -> PageElement? {
        if let match = await bridge.match(target, fieldsOnly: fieldsOnly, on: page), match.score >= 0.6 {
            return match
        }
        let candidates = await bridge.elements(on: page, limit: 60, fieldsOnly: fieldsOnly)
        let lines = candidates.map { "\($0.role): \($0.label)" }
        if let index = await intent.pickElement(for: target, among: lines) {
            return candidates[index]
        }
        if let match = await bridge.match(target, fieldsOnly: fieldsOnly, on: page), match.score >= 0.3 {
            return match
        }
        return nil
    }

    private func summarize() async -> Outcome {
        guard intent.isModelAvailable else {
            return .say(intent.modelUnavailableReason ?? "Summaries need Apple Intelligence")
        }
        let text = await bridge.text(on: page, max: 8000)
        guard text.count > 80 else { return .say("Not enough text on this page") }
        do {
            let summary = try await intent.summarize(title: browser.active.displayTitle, text: text)
            lastSummary = summary
            return Outcome(card: .summary(title: browser.active.displayTitle, text: summary))
        } catch {
            return .say("Couldn't summarize this page")
        }
    }
}
