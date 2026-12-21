import SwiftUI

/// The only control in Brauser: one floating glass capsule, with the voice button beside
/// it. Click the capsule to type (and a row of actions grows out of it); click the button
/// to speak, and again to stop. Cards for questions, help and the API key grow out of it too.
struct GlassPrompt: View {
    @Bindable var model: AppModel
    @Namespace private var glass
    @FocusState private var fieldFocused: Bool
    /// Where the visible pieces are (input, chips, card), in the prompt's own space.
    /// A click outside all of them closes the input, even inside the prompt's box.
    @State private var hitAreas: [String: CGRect] = [:]

    private let spring = Animation.spring(response: 0.42, dampingFraction: 0.82)
    /// The widest the capsule gets.
    private static let slotWidth: CGFloat = 560
    /// Between the capsule and the voice button: more than the glass container's merge
    /// distance, so they stay two shapes.
    private static let voiceGap: CGFloat = 10
    /// Width of the site's name in the small pill.
    @State private var siteWidth: CGFloat = 150

    var body: some View {
        GlassEffectContainer(spacing: 6) {
            VStack(spacing: 10) {
                if let choice = Autofill.shared.choice {
                    PasskeyChoiceCard(choice: choice)
                        .frame(maxWidth: 460)
                        .hitArea("passkeys", in: $hitAreas)
                        .glassEffect(.readable, in: .rect(cornerRadius: 26))
                        .glassEffectID("card", in: glass)
                        .transition(.blurReplace.combined(with: .scale(0.9, anchor: .bottom)))
                } else if let offer = Autofill.shared.offer {
                    SaveOfferCard(offer: offer)
                        .frame(maxWidth: 460)
                        .hitArea("save", in: $hitAreas)
                        .glassEffect(.readable, in: .rect(cornerRadius: 26))
                        .glassEffectID("card", in: glass)
                        .transition(.blurReplace.combined(with: .scale(0.9, anchor: .bottom)))
                } else if let card = model.card {
                    CardView(card: card, model: model)
                        .frame(maxWidth: 560)
                        .hitArea("card", in: $hitAreas)
                        .glassEffect(.readable, in: .rect(cornerRadius: 26))
                        .glassEffectID("card", in: glass)
                        .transition(.blurReplace.combined(with: .scale(0.9, anchor: .bottom)))
                } else if model.phase == .typing {
                    PromptActions(model: model, glass: glass)
                        .hitArea("actions", in: $hitAreas)
                        .transition(.blurReplace.combined(with: .scale(0.85, anchor: .bottom)))
                }
                capsule
                    .hitArea("capsule", in: $hitAreas)
            }
            .coordinateSpace(.named(PromptSpace.name))
            // A click outside the input and its chips closes them.
            .background(OutsideClick(isActive: model.phase == .typing, areas: Array(hitAreas.values)) {
                model.endTyping()
            })
        }
        // The prompt is always light, frosted glass with dark text, also in dark mode.
        .environment(\.colorScheme, .light)
        .animation(spring, value: model.phase)
        .animation(spring, value: model.live.state)
        .animation(spring, value: model.card)
        .animation(spring, value: Autofill.shared.offer)
        .animation(spring, value: Autofill.shared.choice)
        .animation(spring, value: model.status)
        .onChange(of: model.phase) { _, phase in
            fieldFocused = phase == .typing
        }
        // A click straight into the field focuses it before anything else happens.
        .onChange(of: fieldFocused) { _, focused in
            if focused, model.phase == .idle { model.beginTyping() }
        }
        // A new tab while already typing: the cursor stays in the input.
        .onChange(of: model.browser.active.id) { _, _ in
            if model.phase == .typing { fieldFocused = true }
        }
        // Clicking away is handled by `OutsideClick`, not by focus loss: a timer on focus
        // loss could close the chips mid-click, before the button fired.
    }

    // MARK: Capsule

    private var live: RealtimeAgent { model.live }

    private enum Line: Equatable {
        case typing, working, hearing, saying, thinking, status, listening, connecting, idle
    }

    /// Scrolled down to read with nothing going on: a small pill with the site's name.
    private var isCompact: Bool {
        line == .idle && model.card == nil && model.browser.active.isScrolledDown && !model.browser.active.isBlank
    }

    /// What the capsule shows, most important first.
    private var line: Line {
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

    private var capsule: some View {
        let compact = isCompact
        // Both faces are always there and cross over each other: the full one eases back and
        // softens while the site's name sharpens in the same place. Nothing is swapped in or out,
        // and the capsule is never empty.
        return ZStack {
            HStack(spacing: 12) {
                content
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .transition(.blurReplace)
            }
            .padding(.horizontal, 20)
            .frame(width: capsuleWidth, height: 48)
            .scaleEffect(compact ? 0.72 : 1)
            .blur(radius: compact ? 4 : 0)
            .opacity(compact ? 0 : 1)
            .allowsHitTesting(!compact)
            .animation(compact ? .easeOut(duration: 0.22) : .promptReshape, value: compact)

            CompactSite(host: model.browser.active.host)
                .fixedSize()
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { siteWidth = $0 }
                .scaleEffect(compact ? 1 : 1.18)
                .blur(radius: compact ? 0 : 4)
                .opacity(compact ? 1 : 0)
                .animation(compact ? .promptReshape : .easeOut(duration: 0.16), value: compact)
        }
        .frame(width: compact ? min(max(siteWidth + 48, 120), 320) : capsuleWidth, height: compact ? 32 : 48)
        .clipShape(.capsule)
        .overlay { LoadingRing(progress: model.browser.active.page.estimatedProgress, isLoading: model.browser.active.page.isLoading) }
        .contentShape(.capsule)
        .onTapGesture {
            if model.phase == .idle { model.beginTyping() }
            fieldFocused = true
        }
        .glassEffect(capsuleGlass, in: .capsule)
        .glassEffectID("capsule", in: glass)
        // The voice button rides the capsule's right edge, and goes away with the small pill.
        .overlay(alignment: .trailing) {
            VoiceButton(model: model)
                .scaleEffect(compact ? 0.6 : 1)
                .opacity(compact ? 0 : 1)
                .allowsHitTesting(!compact)
                .offset(x: VoiceButton.size + Self.voiceGap)
        }
        // Settles a little lower while small, like Safari's collapsed bar.
        .offset(y: compact ? 14 : 0)
        // A slot that never changes size. The capsule reshapes inside it, around its own centre,
        // so nothing outside has to move: if the layout around it moved instead, that move
        // would not be animated and the capsule would jump sideways before changing size.
        // It is wide enough to hold the voice button too, with the same room on the left so
        // the capsule stays in the middle.
        .frame(width: Self.slotWidth + 2 * (VoiceButton.size + Self.voiceGap), height: 48, alignment: .bottom)
        .animation(.smooth(duration: 0.25), value: line)
        .animation(.promptReshape, value: compact)
    }

    @ViewBuilder
    private var content: some View {
        switch line {
        case .typing, .idle:
            // The field is there while idle too, so a click puts the cursor in it at once:
            // nothing has to be created first.
            ZStack(alignment: .leading) {
                if model.typedText.isEmpty { Placeholder() }
                TextField("", text: $model.typedText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 15, weight: .medium))
                    .focused($fieldFocused)
                    .onSubmit { model.submitTyped() }
                    .onExitCommand { model.cancel() }
                    // Coming back from a voice or status line, the field is new again.
                    .onAppear { if model.phase == .typing { fieldFocused = true } }
            }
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
                lineText("Listening… say what you want", secondary: true)
            }
        }
    }

    private var capsuleGlass: Glass {
        if live.isUserSpeaking { return .regular.tint(.red.opacity(0.45)).interactive() }
        if live.isVoice { return .regular.tint(.red.opacity(0.22)).interactive() }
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
        case .typing, .hearing, .saying, .thinking, .working: Self.slotWidth
        }
    }
}

// MARK: - Pieces

/// The shrunken capsule while reading: just where you are, like Safari on iPhone.
private struct CompactSite: View {
    let host: String

    var body: some View {
        Text(host.isEmpty ? "Brauser" : host)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(.primary.opacity(0.75))
            .lineLimit(1)
            .truncationMode(.middle)
            .allowsHitTesting(false)
    }
}

/// What the empty input says.
private struct Placeholder: View {
    var body: some View {
        Text("Type a command or an address")
            .font(.system(size: 15, weight: .medium))
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .allowsHitTesting(false)
    }
}

/// Beside the capsule: a microphone that starts listening, and a red stop button while
/// it is. It is the one place voice starts from, apart from ⌥ Space.
private struct VoiceButton: View {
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
        .help(on ? "Stop listening (esc)" : "Speak (⌥ Space)")
        .accessibilityLabel(on ? "Stop listening" : "Speak")
        .animation(.smooth(duration: 0.2), value: on)
    }
}

/// Actions that grow out of the capsule while you type.
private struct PromptActions: View {
    let model: AppModel
    let glass: Namespace.ID

    var body: some View {
        let tab = model.browser.active
        HStack(spacing: 10) {
            if !tab.isBlank {
                if tab.page.url != nil {
                    Button { model.copyLink() } label: { ChipLabel(title: "Copy Link", icon: "link") }
                        .chip(id: "copy", in: glass)
                }

                Button { model.newTab() } label: { ChipLabel(title: "New Tab", icon: "plus") }
                .chip(id: "newtab", in: glass)
            }

            // Opens the list of tabs down the side of the window.
            Button { model.toggleTabs() } label: {
                ChipLabel(title: model.showsTabs ? "Hide Tabs" : tabsTitle, icon: "sidebar.left")
            }
            .chip(id: "tabs", in: glass)
        }
    }
}

private extension PromptActions {
    var tabsTitle: String {
        let count = model.browser.tabs.count
        return count > 1 ? "\(count) Tabs" : "Tabs"
    }
}

/// A chip's title and icon, sized to the whole pill. The size sits inside the button's
/// label so a click anywhere on the pill counts, not only on its text.
private struct ChipLabel: View {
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

private extension View {
    /// A small glass action pill around a `ChipLabel`.
    func chip(id: String, in namespace: Namespace.ID) -> some View {
        self
            .buttonStyle(.plain)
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

/// Watches clicks in its window and calls `action` for one that lands outside its
/// own frame, after taking keyboard focus away. The click still goes on to whatever
/// was under it. Menus, the share sheet and other windows are left alone.
private struct OutsideClick: NSViewRepresentable {
    var isActive: Bool
    /// The pieces that count as inside, in the watcher's own (top-left) coordinates.
    var areas: [CGRect]
    var action: () -> Void

    func makeNSView(context: Context) -> Watcher { Watcher() }

    func updateNSView(_ view: Watcher, context: Context) {
        view.isActive = isActive
        view.areas = areas
        view.action = action
    }

    final class Watcher: NSView {
        var isActive = false
        var areas: [CGRect] = []
        var action: () -> Void = {}
        private var monitor: Any?

        // Top-left origin, like SwiftUI, so `areas` line up.
        override var isFlipped: Bool { true }
        // Invisible to clicks itself.
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] event in
                MainActor.assumeIsolated { self?.check(event) }
                return event
            }
        }

        private func check(_ event: NSEvent) {
            guard isActive, let window, event.window === window else { return }
            let point = convert(event.locationInWindow, from: nil)
            guard !areas.contains(where: { $0.contains(point) }) else { return }
            window.makeFirstResponder(nil)
            action()
        }
    }
}

private enum PromptSpace {
    static let name = "prompt"
}

private extension View {
    /// Records this view's frame in the prompt's space under `id`, while it's on screen.
    func hitArea(_ id: String, in areas: Binding<[String: CGRect]>) -> some View {
        onGeometryChange(for: CGRect.self) { $0.frame(in: .named(PromptSpace.name)) } action: { areas.wrappedValue[id] = $0 }
            .onDisappear { areas.wrappedValue[id] = nil }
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
                LinearGradient(colors: [.blue.opacity(0.15), .blue.opacity(0.8), .cyan],
                               startPoint: .leading, endPoint: .trailing),
                style: StrokeStyle(lineWidth: 2, lineCap: .round)
            )
            .opacity(isLoading ? 1 : 0)
            .animation(.easeInOut(duration: 0.3), value: progress)
            .animation(.easeOut(duration: 0.6), value: isLoading)
            .allowsHitTesting(false)
    }
}

extension Animation {
    /// The capsule changing between the full input and the small pill: one soft spring for
    /// its size, place and the fade under it, with a slight overshoot.
    static let promptReshape = Animation.spring(duration: 0.5, bounce: 0.18)
}

extension Glass {
    /// Light, frosted glass: a strong white wash over the blur, so it reads as frosted
    /// rather than clear and dark text stays readable over busy or dark pages.
    static var readable: Glass {
        .regular.tint(.white.opacity(0.6))
    }
}
