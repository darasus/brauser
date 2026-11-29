import Foundation
import Observation

/// Ties voice, intent and the browser together, and holds the prompt's state.
@Observable
final class AppModel {
    enum Phase: Equatable {
        case idle, listening, typing, working
    }

    let browser = BrowserModel()
    let voice = VoiceInput()
    let speaker = Speaker()
    let intent = IntentEngine()
    let bridge = PageBridge()
    @ObservationIgnored private(set) lazy var runner = CommandRunner(
        browser: browser, bridge: bridge, intent: intent, speaker: speaker
    )

    var phase: Phase = .idle
    var typedText = ""
    /// Short feedback shown in the capsule for a moment ("Opening github.com").
    private(set) var status: String?
    /// What the user just said, shown while it runs.
    private(set) var heard: String?
    var card: Card?

    @ObservationIgnored private var pending: (@MainActor () async -> Outcome)?
    @ObservationIgnored private var statusTask: Task<Void, Never>?
    @ObservationIgnored private var silenceTask: Task<Void, Never>?

    /// Pause after the last word before the command runs.
    static let endOfSpeechDelay: Duration = .milliseconds(1100)
    /// Give up if nothing is said for this long.
    static let noSpeechTimeout: Duration = .seconds(7)

    init() {
        intent.prewarm()
    }

    // MARK: Voice

    func toggleListening() {
        phase == .listening ? finishListening() : startListening()
    }

    func startListening() {
        guard phase != .listening else { return }
        speaker.stop()
        if pending == nil { card = nil }
        heard = nil
        status = nil
        phase = .listening
        scheduleSilence(after: Self.noSpeechTimeout)
        Task {
            do {
                try await voice.start { [weak self] in self?.speechChanged() }
            } catch {
                phase = .idle
                show(error.localizedDescription, for: .seconds(5))
            }
        }
    }

    func finishListening() {
        guard phase == .listening else { return }
        silenceTask?.cancel()
        phase = .working
        Task {
            let text = await voice.stop()
            if text.isEmpty {
                phase = .idle
                show("Didn't catch that")
            } else {
                await handle(text)
            }
        }
    }

    private func speechChanged() {
        guard phase == .listening, !voice.transcript.isEmpty else { return }
        scheduleSilence(after: Self.endOfSpeechDelay)
    }

    private func scheduleSilence(after delay: Duration) {
        silenceTask?.cancel()
        silenceTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            self?.finishListening()
        }
    }

    // MARK: Typing

    func beginTyping() {
        if phase == .listening { Task { await voice.cancel() } }
        silenceTask?.cancel()
        phase = .typing
    }

    func submitTyped() {
        let text = typedText.trimmingCharacters(in: .whitespacesAndNewlines)
        typedText = ""
        guard !text.isEmpty else {
            phase = .idle
            return
        }
        phase = .working
        Task { await handle(text) }
    }

    /// Escape: stop whatever is happening.
    func cancel() {
        silenceTask?.cancel()
        if phase == .listening { Task { await voice.cancel() } }
        speaker.stop()
        pending = nil
        card = nil
        typedText = ""
        phase = .idle
    }

    // MARK: Commands

    /// Runs a command given as text — from speech, the keyboard, or a start-page suggestion.
    func handle(_ utterance: String) async {
        heard = utterance
        phase = .working
        let tab = browser.active
        let context = PageContext(
            title: tab.isBlank ? "" : tab.displayTitle,
            url: tab.page.url?.absoluteString ?? "",
            tabTitles: browser.tabs.map(\.displayTitle)
        )
        let command = await intent.parse(utterance, context: context)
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
                return
            case .cancel:
                show("Cancelled")
                return
            default:
                break // Anything else drops the question and runs the new command.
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

    private func apply(_ outcome: Outcome) {
        if let action = outcome.confirm {
            pending = action
            card = outcome.card ?? .confirm("Go ahead?")
            return
        }
        if let newCard = outcome.card { card = newCard }
        if let message = outcome.message { show(message) }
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

    var hasPendingQuestion: Bool { pending != nil }
}
