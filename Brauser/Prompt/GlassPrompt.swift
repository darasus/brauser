import SwiftUI

/// The only control in Brauser: a floating glass capsule with a mic, plus a card
/// that grows out of it for summaries, questions and help.
struct GlassPrompt: View {
    @Bindable var model: AppModel
    @Namespace private var glass
    @FocusState private var fieldFocused: Bool

    var body: some View {
        GlassEffectContainer(spacing: 14) {
            VStack(spacing: 12) {
                if let card = model.card {
                    CardView(card: card, model: model)
                        .frame(maxWidth: 560)
                        .glassEffect(.readable, in: .rect(cornerRadius: 26))
                        .glassEffectID("card", in: glass)
                        .transition(.blurReplace.combined(with: .scale(0.9, anchor: .bottom)))
                }

                HStack(spacing: 10) {
                    micButton
                    capsule
                    if model.browser.tabs.count > 1 {
                        tabBadge
                    }
                }
            }
        }
        .animation(.spring(response: 0.42, dampingFraction: 0.82), value: model.phase)
        .animation(.spring(response: 0.42, dampingFraction: 0.82), value: model.live.state)
        .animation(.spring(response: 0.42, dampingFraction: 0.82), value: model.card)
        .animation(.spring(response: 0.42, dampingFraction: 0.82), value: model.status)
        .animation(.spring(response: 0.42, dampingFraction: 0.82), value: model.browser.tabs.count)
        .onChange(of: model.phase) { _, phase in
            fieldFocused = phase == .typing
        }
    }

    // MARK: Pieces

    private var live: RealtimeAgent { model.live }

    private var micButton: some View {
        Button {
            model.toggleLive()
        } label: {
            ZStack {
                if live.state == .connecting {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: live.isActive ? "waveform" : "mic.fill")
                        .font(.system(size: 17, weight: .semibold))
                        .symbolEffect(.variableColor.iterative, isActive: live.isUserSpeaking || live.isSpeaking)
                        .contentTransition(.symbolEffect(.replace))
                }
            }
            .frame(width: 48, height: 48)
            .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .glassEffect(micGlass, in: .circle)
        .glassEffectID("mic", in: glass)
        .help(live.isActive ? "Stop listening (⌥ Space)" : "Listen (⌥ Space)")
    }

    private var micGlass: Glass {
        if live.isUserSpeaking { return .regular.tint(.red.opacity(0.55)).interactive() }
        if live.isActive { return .regular.tint(.red.opacity(0.28)).interactive() }
        return .readable.interactive()
    }

    private enum Line: Equatable {
        case typing, working, hearing, saying, thinking, status, listening, page, start
    }

    /// What the capsule shows, most important first.
    private var line: Line {
        if model.phase == .typing { return .typing }
        if model.phase == .working { return .working }
        if live.isUserSpeaking || (live.isThinking && !live.heard.isEmpty) { return live.isUserSpeaking ? .hearing : .thinking }
        if live.isSpeaking || !live.saying.isEmpty { return .saying }
        if live.isThinking { return .thinking }
        if model.status != nil { return .status }
        if live.isActive { return .listening }
        return model.browser.active.isBlank ? .start : .page
    }

    private var capsule: some View {
        ZStack(alignment: .leading) {
            switch line {
            case .typing:
                TextField("Say or type anything", text: $model.typedText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 15, weight: .medium))
                    .focused($fieldFocused)
                    .onSubmit { model.submitTyped() }
                    .onExitCommand { model.cancel() }
            case .working:
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    lineText(model.heard.map { "“\($0)”" } ?? "Working…")
                }
            case .hearing:
                HStack(spacing: 12) {
                    LevelBars(level: live.micLevel)
                    lineText(live.heard.isEmpty ? "…" : live.heard, head: true)
                }
            case .thinking:
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    lineText(live.heard.isEmpty ? "Working…" : live.heard, head: true, secondary: true)
                }
            case .saying:
                HStack(spacing: 10) {
                    Image(systemName: "speaker.wave.2.fill")
                        .symbolEffect(.variableColor.iterative, isActive: live.isSpeaking)
                        .foregroundStyle(.secondary)
                    lineText(live.saying, head: true)
                }
            case .status:
                lineText(model.status ?? "")
            case .listening:
                HStack(spacing: 12) {
                    LevelBars(level: live.micLevel)
                    lineText(model.browser.active.isBlank ? "Listening" : model.browser.active.displayTitle, secondary: true)
                }
            case .start:
                lineText(model.hasAPIKey ? "⌥ Space and say where to go" : "⌥ Space to connect voice", secondary: true)
            case .page:
                HStack(spacing: 8) {
                    Text(model.browser.active.displayTitle)
                        .font(.system(size: 14, weight: .semibold))
                        .lineLimit(1)
                    Text(model.browser.active.host)
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .layoutPriority(-1)
                }
            }
        }
        .transition(.blurReplace)
        .padding(.horizontal, 20)
        .frame(width: capsuleWidth, height: 48, alignment: .leading)
        .overlay { LoadingRing(progress: model.browser.active.page.estimatedProgress, isLoading: model.browser.active.page.isLoading) }
        .contentShape(.capsule)
        .onTapGesture { if model.phase == .idle { model.beginTyping() } }
        .glassEffect(.readable.interactive(), in: .capsule)
        .glassEffectID("capsule", in: glass)
        .animation(.smooth(duration: 0.25), value: line)
    }

    private func lineText(_ text: String, head: Bool = false, secondary: Bool = false) -> some View {
        Text(text)
            .font(.system(size: 15, weight: .medium))
            .foregroundStyle(secondary ? .secondary : .primary)
            .lineLimit(1)
            .truncationMode(head ? .head : .tail)
            .contentTransition(.interpolate)
    }

    private var capsuleWidth: CGFloat {
        switch line {
        case .page: 360
        case .start, .listening, .status: 420
        case .typing, .hearing, .saying, .thinking, .working: 540
        }
    }

    private var tabBadge: some View {
        Menu {
            ForEach(Array(model.browser.tabs.enumerated()), id: \.element.id) { index, tab in
                Button(tab.displayTitle) { model.browser.select(index) }
            }
            Divider()
            Button("New Tab") { model.browser.newTab() }
            Button("Close Tab") { model.browser.closeActiveTab() }
        } label: {
            Text("\(model.browser.tabs.count)")
                .font(.system(size: 14, weight: .bold, design: .rounded))
                .frame(width: 48, height: 48)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .glassEffect(.readable.interactive(), in: .circle)
        .glassEffectID("tabs", in: glass)
        .transition(.blurReplace.combined(with: .scale(0.6)))
    }
}

/// A live microphone level meter.
private struct LevelBars: View {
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

/// Page loading progress, drawn as light running along the capsule's edge.
private struct LoadingRing: View {
    let progress: Double
    let isLoading: Bool

    var body: some View {
        Capsule()
            .trim(from: 0, to: isLoading ? max(0.04, progress) : 0)
            .stroke(
                LinearGradient(colors: [.white.opacity(0.1), .white.opacity(0.9), .cyan.opacity(0.8)],
                               startPoint: .leading, endPoint: .trailing),
                style: StrokeStyle(lineWidth: 2, lineCap: .round)
            )
            .opacity(isLoading ? 1 : 0)
            .animation(.easeInOut(duration: 0.3), value: progress)
            .animation(.easeOut(duration: 0.6), value: isLoading)
            .allowsHitTesting(false)
    }
}

extension Glass {
    /// Regular glass with a light wash of the window color, so text on it stays
    /// readable over busy pages in both light and dark appearance.
    static var readable: Glass {
        .regular.tint(Color(nsColor: .windowBackgroundColor).opacity(0.55))
    }
}
