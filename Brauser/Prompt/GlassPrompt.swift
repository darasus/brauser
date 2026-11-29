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
        .animation(.spring(response: 0.42, dampingFraction: 0.82), value: model.card)
        .animation(.spring(response: 0.42, dampingFraction: 0.82), value: model.status)
        .animation(.spring(response: 0.42, dampingFraction: 0.82), value: model.browser.tabs.count)
        .onChange(of: model.phase) { _, phase in
            fieldFocused = phase == .typing
        }
    }

    // MARK: Pieces

    private var isListening: Bool { model.phase == .listening }

    private var micButton: some View {
        Button {
            model.toggleListening()
        } label: {
            Image(systemName: isListening ? "waveform" : "mic.fill")
                .font(.system(size: 17, weight: .semibold))
                .symbolEffect(.variableColor.iterative, isActive: isListening)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 48, height: 48)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .glassEffect(isListening ? .regular.tint(.red.opacity(0.5)).interactive() : .readable.interactive(), in: .circle)
        .glassEffectID("mic", in: glass)
        .help("Listen (⌥ Space)")
    }

    private var capsule: some View {
        ZStack(alignment: .leading) {
            switch model.phase {
            case .typing:
                TextField("Say or type a command", text: $model.typedText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 15, weight: .medium))
                    .focused($fieldFocused)
                    .onSubmit { model.submitTyped() }
                    .onExitCommand { model.cancel() }
            case .listening:
                HStack(spacing: 12) {
                    LevelBars(level: model.voice.level)
                    Text(model.voice.preparing ?? (model.voice.transcript.isEmpty ? "Listening…" : model.voice.transcript))
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(model.voice.transcript.isEmpty ? .secondary : .primary)
                        .lineLimit(1)
                        .truncationMode(.head)
                        .contentTransition(.interpolate)
                }
            case .working:
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text(model.heard.map { "“\($0)”" } ?? "Working…")
                        .font(.system(size: 15, weight: .medium))
                        .lineLimit(1)
                }
            case .idle:
                idleContent
            }
        }
        .padding(.horizontal, 20)
        .frame(width: capsuleWidth, height: 48, alignment: .leading)
        .overlay { LoadingRing(progress: model.browser.active.page.estimatedProgress, isLoading: model.browser.active.page.isLoading) }
        .contentShape(.capsule)
        .onTapGesture { if model.phase == .idle { model.beginTyping() } }
        .glassEffect(.readable.interactive(), in: .capsule)
        .glassEffectID("capsule", in: glass)
    }

    @ViewBuilder
    private var idleContent: some View {
        if let status = model.status {
            Text(status)
                .font(.system(size: 15, weight: .medium))
                .lineLimit(1)
                .transition(.blurReplace)
        } else if model.browser.active.isBlank {
            Text("Say where to go — ⌥ Space")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(.secondary)
        } else {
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
            .transition(.blurReplace)
        }
    }

    private var capsuleWidth: CGFloat {
        switch model.phase {
        case .idle: model.status == nil && !model.browser.active.isBlank ? 360 : 420
        case .listening, .typing: 520
        case .working: 460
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
