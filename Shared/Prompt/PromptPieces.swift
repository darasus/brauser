import SwiftUI

/// What the input shows, most important first. The Mac's capsule and the iPhone's bar
/// both ask this.
enum PromptLine: Equatable {
    case typing, working, hearing, saying, thinking, status, listening, connecting, idle

    static func current(_ model: AppModel) -> PromptLine {
        let live = model.live
        if model.phase == .typing { return .typing }
        if model.phase == .working { return .working }
        if live.isUserSpeaking { return .hearing }
        if live.isSpeaking || !live.saying.isEmpty { return .saying }
        if live.isThinking { return .thinking }
        if model.status != nil { return .status }
        // A session that only answers something typed is working, not listening.
        if live.state == .connecting { return live.isVoice ? .connecting : .thinking }
        if live.isVoice { return .listening }
        return .idle
    }
}

/// The input's line while it isn't a text field: working, hearing you, answering, and so on.
struct PromptLineContent: View {
    let model: AppModel
    let line: PromptLine

    private var live: RealtimeAgent { model.live }

    var body: some View {
        switch line {
        case .typing, .idle:
            PromptPlaceholder()
        case .working:
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                text(model.heard.map { "“\($0)”" } ?? "Working…")
            }
        case .hearing:
            HStack(spacing: 12) {
                LevelBars(level: live.micLevel)
                text(live.heard.isEmpty ? "…" : live.heard, head: true)
            }
        case .thinking:
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                text(live.heard.isEmpty ? "Working…" : live.heard, head: true, secondary: true)
            }
        case .saying:
            HStack(spacing: 10) {
                Image(systemName: "speaker.wave.2.fill")
                    .symbolEffect(.variableColor.iterative, isActive: live.isSpeaking)
                    .foregroundStyle(.secondary)
                text(live.saying, head: true)
            }
        case .status:
            text(model.status ?? "")
        case .connecting:
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                text("Connecting…", secondary: true)
            }
        case .listening:
            HStack(spacing: 12) {
                LevelBars(level: live.micLevel)
                text("Listening… say what you want", secondary: true)
            }
        }
    }

    private func text(_ text: String, head: Bool = false, secondary: Bool = false) -> some View {
        Text(text)
            .font(.system(size: 15, weight: .medium))
            .foregroundStyle(secondary ? .secondary : .primary)
            .lineLimit(1)
            .truncationMode(head ? .head : .tail)
            .contentTransition(.interpolate)
    }
}

/// What the empty input says.
struct PromptPlaceholder: View {
    var body: some View {
        Text("Type a command or an address")
            .font(.system(size: 15, weight: .medium))
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .allowsHitTesting(false)
    }
}

/// Beside the input: a microphone that starts listening, and a red stop button while
/// it is. It is the one place voice starts from, apart from ⌥ Space on the Mac.
struct VoiceButton: View {
    let model: AppModel

    static let size: CGFloat = 48

    var body: some View {
        let on = model.live.isVoice
        Button { model.toggleVoice() } label: {
            Image(systemName: on ? "stop.fill" : "mic.fill")
                .font(.system(size: on ? 15 : 17, weight: .semibold))
                .foregroundStyle(on ? Color.white : Color.primary.opacity(0.8))
                .contentTransition(.symbolEffect(.replace))
                .frame(width: Self.size, height: Self.size)
                // A solid red disc, not a tint on the glass: a tint washes out when the
                // window isn't the active one, and stop has to be findable at a glance.
                .background(Color(red: 0.90, green: 0.20, blue: 0.19).opacity(on ? 1 : 0), in: .circle)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .focusable(false)
        .glassEffect(.readable.interactive(), in: .circle)
        #if os(macOS)
        .help(on ? "Stop listening (esc)" : "Speak (⌥ Space)")
        #endif
        .accessibilityLabel(on ? "Stop listening" : "Speak")
        .animation(.smooth(duration: 0.2), value: on)
    }
}

/// A chip's title and icon, sized to the whole pill. The size sits inside the button's
/// label so a click anywhere on the pill counts, not only on its text.
struct ChipLabel: View {
    let title: String
    let icon: String

    var body: some View {
        Label(title, systemImage: icon)
            .labelStyle(.titleAndIcon)
            .font(.system(size: 13, weight: .medium))
            .padding(.horizontal, 14)
            .frame(height: 34)
            .contentShape(.capsule)
    }
}

extension View {
    /// A small glass action pill around a `ChipLabel`.
    func chip(id: String, in namespace: Namespace.ID) -> some View {
        self
            .buttonStyle(.plain)
            .glassEffect(.readable.interactive(), in: .capsule)
            .glassEffectID(id, in: namespace)
    }

    /// Keeps the rest of the app in step with the page on screen: a new address clears what
    /// belonged to the old one, and the live model is told where the user is.
    func followsPages(_ model: AppModel) -> some View {
        self
            .onChange(of: model.browser.active.page.url) { _, _ in
                model.runner.pageChanged()
                model.browser.active.labelsShown = false
                model.browser.active.isScrolledDown = false
                model.sendPageContext()
                Autofill.shared.tabChanged()
            }
            .onChange(of: model.browser.active.page.title) { _, _ in model.sendPageContext() }
            .onChange(of: model.browser.active.id) { _, _ in
                model.sendPageContext()
                Autofill.shared.tabChanged()
            }
    }
}

/// A live microphone level meter.
struct LevelBars: View {
    let level: Float
    private let weights: [CGFloat] = [0.55, 0.85, 1, 0.75, 0.5]

    var body: some View {
        HStack(spacing: 3) {
            ForEach(weights.indices, id: \.self) { i in
                Capsule()
                    .frame(width: 3, height: 6 + 18 * CGFloat(level) * weights[i])
            }
        }
        .frame(height: 24)
        .foregroundStyle(.primary.opacity(0.8))
        .animation(.easeOut(duration: 0.12), value: level)
    }
}

/// A soft edge at the bottom of the page: the page blurs and fades out under the input.
/// The blur grows in towards the bottom, like iOS's scroll edge effect.
struct BottomFade: View {
    var compact: Bool
    /// The page's own colour down there, so the fade belongs to the page.
    var color: PageColor?

    var body: some View {
        let tint = color.map { Color(red: $0.red, green: $0.green, blue: $0.blue) } ?? .white
        ZStack {
            Rectangle()
                .fill(.ultraThinMaterial)
                .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black.opacity(0.6), location: 0.5),
                                             .init(color: .black, location: 1)],
                                     startPoint: .top, endPoint: .bottom))
            LinearGradient(stops: [.init(color: tint.opacity(0), location: 0), .init(color: tint.opacity(0.5), location: 0.5),
                                   .init(color: tint.opacity(0.9), location: 1)],
                           startPoint: .top, endPoint: .bottom)
        }
        .environment(\.colorScheme, color?.isDark == true ? .dark : .light)
        .frame(height: compact ? 92 : 136)
        .allowsHitTesting(false)
        .animation(.promptReshape, value: compact)
        .animation(.easeInOut(duration: 0.35), value: color)
    }
}
