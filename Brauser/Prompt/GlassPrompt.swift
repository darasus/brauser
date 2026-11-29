import SwiftUI

/// The only control in Brauser: one floating glass capsule. Click it to type (and
/// a row of actions grows out of it); tap ⌥ to speak. Cards for questions, help
/// and the API key grow out of it too.
struct GlassPrompt: View {
    @Bindable var model: AppModel
    @Namespace private var glass
    @FocusState private var fieldFocused: Bool

    private let spring = Animation.spring(response: 0.42, dampingFraction: 0.82)

    var body: some View {
        GlassEffectContainer(spacing: 6) {
            VStack(spacing: 10) {
                if let card = model.card {
                    CardView(card: card, model: model)
                        .frame(maxWidth: 560)
                        .glassEffect(.readable, in: .rect(cornerRadius: 26))
                        .glassEffectID("card", in: glass)
                        .transition(.blurReplace.combined(with: .scale(0.9, anchor: .bottom)))
                } else if model.phase == .typing {
                    PromptActions(model: model, glass: glass)
                        .transition(.blurReplace.combined(with: .scale(0.85, anchor: .bottom)))
                }
                capsule
            }
        }
        .animation(spring, value: model.phase)
        .animation(spring, value: model.live.state)
        .animation(spring, value: model.card)
        .animation(spring, value: model.status)
        .onChange(of: model.phase) { _, phase in
            fieldFocused = phase == .typing
        }
        .onChange(of: fieldFocused) { _, focused in
            // Clicking the page ends typing. Wait a beat so a click on an action chip runs first.
            guard !focused, model.phase == .typing else { return }
            Task {
                try? await Task.sleep(for: .milliseconds(200))
                if !fieldFocused, model.phase == .typing { model.endTyping() }
            }
        }
    }

    // MARK: Capsule

    private var live: RealtimeAgent { model.live }

    private enum Line: Equatable {
        case typing, working, hearing, saying, thinking, status, listening, connecting, idle
    }

    /// What the capsule shows, most important first.
    private var line: Line {
        if model.phase == .typing { return .typing }
        if model.phase == .working { return .working }
        if live.isUserSpeaking { return .hearing }
        if live.isSpeaking || !live.saying.isEmpty { return .saying }
        if live.isThinking { return .thinking }
        if model.status != nil { return .status }
        if live.state == .connecting { return .connecting }
        if live.isActive { return .listening }
        return .idle
    }

    private var capsule: some View {
        HStack(spacing: 12) {
            content
                .frame(maxWidth: .infinity, alignment: .leading)
                .transition(.blurReplace)
            if line == .typing || line == .idle {
                OptionKey(action: model.toggleLive)
            }
        }
        .padding(.leading, 20)
        .padding(.trailing, 10)
        .frame(width: capsuleWidth, height: 48)
        .overlay { LoadingRing(progress: model.browser.active.page.estimatedProgress, isLoading: model.browser.active.page.isLoading) }
        .contentShape(.capsule)
        .onTapGesture { if model.phase == .idle { model.beginTyping() } }
        .glassEffect(capsuleGlass, in: .capsule)
        .glassEffectID("capsule", in: glass)
        .animation(.smooth(duration: 0.25), value: line)
    }

    @ViewBuilder
    private var content: some View {
        switch line {
        case .typing:
            ZStack(alignment: .leading) {
                if model.typedText.isEmpty { Placeholder() }
                TextField("", text: $model.typedText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 15, weight: .medium))
                    .focused($fieldFocused)
                    .onSubmit { model.submitTyped() }
                    .onExitCommand { model.cancel() }
            }
        case .idle:
            Placeholder()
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
        case .connecting:
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                lineText("Connecting…", secondary: true)
            }
        case .listening:
            HStack(spacing: 12) {
                LevelBars(level: live.micLevel)
                HStack(spacing: 5) {
                    lineText("Listening — tap", secondary: true)
                    KeyCap()
                    lineText("to stop", secondary: true)
                }
            }
        }
    }

    private var capsuleGlass: Glass {
        if live.isUserSpeaking { return .regular.tint(.red.opacity(0.45)).interactive() }
        if live.isActive { return .regular.tint(.red.opacity(0.22)).interactive() }
        return .readable.interactive()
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
        case .idle, .status, .connecting, .listening: 440
        case .typing, .hearing, .saying, .thinking, .working: 560
        }
    }
}

// MARK: - Pieces

/// "Type or press ⌥ to speak".
private struct Placeholder: View {
    var body: some View {
        HStack(spacing: 5) {
            Text("Type or press")
            KeyCap()
            Text("to speak")
        }
        .font(.system(size: 15, weight: .medium))
        .foregroundStyle(.secondary)
        .allowsHitTesting(false)
    }
}

/// The ⌥ key, drawn as a small keycap.
private struct KeyCap: View {
    var body: some View {
        Image(systemName: "option")
            .font(.system(size: 11, weight: .semibold))
            .frame(width: 22, height: 20)
            .background(.primary.opacity(0.1), in: .rect(cornerRadius: 5, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(.primary.opacity(0.18), lineWidth: 0.5))
    }
}

/// The voice button at the capsule's end: the ⌥ key, clickable.
private struct OptionKey: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "option")
                .font(.system(size: 14, weight: .semibold))
                .frame(width: 34, height: 34)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .background(.primary.opacity(0.08), in: .circle)
        .help("Speak (tap ⌥)")
    }
}

/// Actions that grow out of the capsule while you type.
private struct PromptActions: View {
    let model: AppModel
    let glass: Namespace.ID

    var body: some View {
        let tab = model.browser.active
        HStack(spacing: 10) {
            if let url = tab.page.url, !tab.isBlank {
                ShareLink(item: url, subject: Text(tab.displayTitle)) {
                    Label("Share", systemImage: "square.and.arrow.up")
                }
                .chip(id: "share", in: glass)

                Button("Copy Link", systemImage: "link") { model.copyLink() }
                    .chip(id: "copy", in: glass)

                Button("Open in Safari", systemImage: "safari") { model.openInSafari() }
                    .chip(id: "safari", in: glass)
            }

            Button("New Tab", systemImage: "plus") {
                model.browser.newTab()
                model.endTyping()
            }
            .chip(id: "newtab", in: glass)

            if model.browser.tabs.count > 1 {
                Menu {
                    ForEach(Array(model.browser.tabs.enumerated()), id: \.element.id) { index, item in
                        Button(item.displayTitle) {
                            model.browser.select(index)
                            model.endTyping()
                        }
                    }
                    Divider()
                    Button("Close Tab") { model.browser.closeActiveTab() }
                } label: {
                    Label("\(model.browser.tabs.count) Tabs", systemImage: "square.on.square")
                }
                .menuStyle(.button)
                .menuIndicator(.hidden)
                .chip(id: "tabs", in: glass)
            }

            if tab.isBlank {
                Button("What can I say?", systemImage: "sparkles") {
                    model.endTyping()
                    model.card = .help
                }
                .chip(id: "help", in: glass)
            }
        }
    }
}

private extension View {
    /// A small glass action pill.
    func chip(id: String, in namespace: Namespace.ID) -> some View {
        self
            .labelStyle(.titleAndIcon)
            .font(.system(size: 13, weight: .medium))
            .buttonStyle(.plain)
            .padding(.horizontal, 14)
            .frame(height: 34)
            .contentShape(.capsule)
            .glassEffect(.readable.interactive(), in: .capsule)
            .glassEffectID(id, in: namespace)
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
