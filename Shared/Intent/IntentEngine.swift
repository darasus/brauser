import Foundation
import FoundationModels

/// What the model fills in when it reads a spoken command.
@Generable
enum ModelAction {
    case open, search, back, forward, reload, home
    case scrollDown, scrollUp, scrollToTop, scrollToBottom, scrollToText
    case click, clickNumber, type, submit, find
    case zoomIn, zoomOut, zoomReset, showLabels, hideLabels, playPause
    case summarize, readAloud, stopReading
    case newTab, closeTab, nextTab, previousTab, switchTab
    case help, confirm, cancel
}

@Generable
struct ModelCommand {
    @Guide(description: "The browser action the user asked for.")
    var action: ModelAction

    @Guide(description: "open: a website name, domain or URL. search: the search query, in the user's own words and language. click: the visible text of the link or button, or a description like 'first result'. type: the field to type into, or empty. find/scrollToText: the text to look for. switchTab: the tab's site or title. Otherwise empty.")
    var target: String

    @Guide(description: "search only: the site to search on, like youtube or wikipedia, or empty for a web search.")
    var site: String

    @Guide(description: "type only: the exact text to type, in the user's language.")
    var text: String

    @Guide(description: "clickNumber only: the label number the user said; otherwise 0.")
    var number: Int
}

@Generable
struct ElementChoice {
    @Guide(description: "Index of the element that best matches what the user wants, or -1 if none matches.")
    var index: Int
}

/// Context about the current page, given to the model.
struct PageContext: Sendable {
    var title: String
    var url: String
    var tabTitles: [String]
}

/// Turns an utterance into a `BrowserCommand`: fast rules first, then the on-device
/// model, then a sensible fallback (treat it as a web search).
final class IntentEngine {
    static let instructions = """
    You control a web browser by voice. Turn what the user says into one browser action.
    The user may speak any language. Keep search queries and typed text in the user's language, exactly as said.
    Use "open" only for websites (a site name, domain or URL). Use "search" for questions and things to look up.
    Use "click" for links, buttons and results on the current page, for example "open the first result" is click with target "first result".
    Use "type" to put text into a field on the page, and "submit" to send a form.
    If the user says a number to pick a label, use clickNumber.
    """

    var isModelAvailable: Bool {
        if case .available = SystemLanguageModel.default.availability { return true }
        return false
    }

    var modelUnavailableReason: String? {
        switch SystemLanguageModel.default.availability {
        case .available: nil
        case .unavailable(.deviceNotEligible): "This Mac doesn't support Apple Intelligence."
        case .unavailable(.appleIntelligenceNotEnabled): "Turn on Apple Intelligence in System Settings for free-form commands."
        case .unavailable(.modelNotReady): "The Apple Intelligence model is still downloading."
        case .unavailable: "Apple Intelligence isn't available."
        }
    }

    func prewarm() {
        guard isModelAvailable else { return }
        LanguageModelSession(instructions: Self.instructions).prewarm()
    }

    func parse(_ utterance: String, context: PageContext) async -> BrowserCommand {
        if let fast = FastMatcher.parse(utterance) { return fast }
        if isModelAvailable, let modeled = try? await modelParse(utterance, context: context) {
            return modeled
        }
        return Self.fallback(utterance)
    }

    /// Without the model: "open X" opens a guessed site or clicks X; everything else is a search.
    static func fallback(_ utterance: String) -> BrowserCommand {
        let s = FastMatcher.normalize(utterance)
        if let m = FastMatcher.captures(#"^(?:open|go to|visit|take me to) (.+)$"#, s) {
            return URLResolver.url(for: m[0]) != nil && !m[0].contains(" ") ? .open(m[0]) : .click(m[0])
        }
        if URLResolver.isNavigable(s) { return .open(s) }
        return .search(query: utterance.trimmingCharacters(in: .whitespacesAndNewlines), site: nil)
    }

    private func modelParse(_ utterance: String, context: PageContext) async throws -> BrowserCommand {
        let session = LanguageModelSession(instructions: Self.instructions)
        let prompt = """
        Current page: \(context.title.isEmpty ? "start page" : context.title) \(context.url)
        Open tabs: \(context.tabTitles.joined(separator: " | "))
        User said: \(utterance)
        """
        let response = try await session.respond(to: prompt, generating: ModelCommand.self)
        return Self.command(from: response.content, utterance: utterance)
    }

    static func command(from m: ModelCommand, utterance: String) -> BrowserCommand {
        let target = m.target.trimmingCharacters(in: .whitespacesAndNewlines)
        let site = m.site.trimmingCharacters(in: .whitespacesAndNewlines)
        switch m.action {
        case .open: return target.isEmpty ? fallback(utterance) : .open(target)
        case .search: return .search(query: target.isEmpty ? utterance : target, site: site.isEmpty ? nil : site)
        case .back: return .back
        case .forward: return .forward
        case .reload: return .reload
        case .home: return .home
        case .scrollDown: return .scroll(up: false, amount: .page)
        case .scrollUp: return .scroll(up: true, amount: .page)
        case .scrollToTop: return .scrollToTop
        case .scrollToBottom: return .scrollToBottom
        case .scrollToText: return target.isEmpty ? .scroll(up: false, amount: .page) : .scrollTo(target)
        case .click: return .click(target.isEmpty ? utterance : target)
        case .clickNumber: return m.number > 0 ? .clickNumber(m.number) : .showLabels
        case .type: return .type(text: m.text.isEmpty ? target : m.text, field: target.isEmpty || m.text.isEmpty ? nil : target)
        case .submit: return .submit
        case .find: return .find(target.isEmpty ? utterance : target)
        case .zoomIn: return .zoomIn
        case .zoomOut: return .zoomOut
        case .zoomReset: return .zoomReset
        case .showLabels: return .showLabels
        case .hideLabels: return .hideLabels
        case .playPause: return .playPause
        case .summarize: return .summarize
        case .readAloud: return .readAloud
        case .stopReading: return .stopReading
        case .newTab: return .newTab(target.isEmpty ? nil : target)
        case .closeTab: return .closeTab
        case .nextTab: return .nextTab
        case .previousTab: return .previousTab
        case .switchTab: return .switchTab(target)
        case .help: return .help
        case .confirm: return .confirm
        case .cancel: return .cancel
        }
    }

    // MARK: Helpers the runner uses

    /// Asks the model which page element the user meant. `elements` are "role: label" lines.
    func pickElement(for target: String, among elements: [String]) async -> Int? {
        guard isModelAvailable, !elements.isEmpty else { return nil }
        let list = elements.enumerated().map { "\($0.offset): \($0.element)" }.joined(separator: "\n")
        let session = LanguageModelSession(instructions: "You pick which element on a web page the user means. Answer with its index.")
        let prompt = "The user wants: \(target)\n\nElements on the page, in reading order:\n\(list)"
        guard let choice = try? await session.respond(to: prompt, generating: ElementChoice.self).content,
              elements.indices.contains(choice.index)
        else { return nil }
        return choice.index
    }

    /// A short summary of page text, in the page's language.
    func summarize(title: String, text: String) async throws -> String {
        let session = LanguageModelSession(instructions: "You summarize web pages in 3 to 5 short bullet points, starting each with \"• \". Write in the same language as the page. No preamble.")
        var body = String(text.prefix(6000))
        do {
            return try await session.respond(to: "Title: \(title)\n\n\(body)").content
        } catch LanguageModelSession.GenerationError.exceededContextWindowSize {
            body = String(text.prefix(2500))
            let retry = LanguageModelSession(instructions: "You summarize web pages in 3 to 5 short bullet points, starting each with \"• \". Write in the same language as the page. No preamble.")
            return try await retry.respond(to: "Title: \(title)\n\n\(body)").content
        }
    }
}
