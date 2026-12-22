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
                } else if let item = Downloads.shared.highlight {
                    DownloadPill(item: item, model: model)
                        .glassEffect(.readable.interactive(), in: .capsule)
                        .glassEffectID("download", in: glass)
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
        .animation(spring, value: Downloads.shared.highlight?.id)
        .animation(spring, value: Downloads.shared.highlight?.state)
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

    private typealias Line = PromptLine

    /// Scrolled down to read with nothing going on: a small pill with the site's name.
    private var isCompact: Bool {
        line == .idle && model.card == nil && model.browser.active.isScrolledDown && !model.browser.active.isBlank
    }

    private var line: Line { PromptLine.current(model) }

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
                if model.typedText.isEmpty { PromptPlaceholder() }
                TextField("", text: $model.typedText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 15, weight: .medium))
                    .focused($fieldFocused)
                    .onSubmit { model.submitTyped() }
                    .onExitCommand { model.cancel() }
                    // Coming back from a voice or status line, the field is new again.
                    .onAppear { if model.phase == .typing { fieldFocused = true } }
            }
        default:
            PromptLineContent(model: model, line: line)
        }
    }

    private var capsuleGlass: Glass {
        if live.isUserSpeaking { return .regular.tint(.red.opacity(0.45)).interactive() }
        if live.isVoice { return .regular.tint(.red.opacity(0.22)).interactive() }
        return .readable.interactive()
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

            if !Downloads.shared.items.isEmpty {
                Button { model.showDownloads() } label: { ChipLabel(title: "Downloads", icon: "arrow.down.circle") }
                    .chip(id: "downloads", in: glass)
            }
        }
    }
}

private extension PromptActions {
    var tabsTitle: String {
        let count = model.browser.tabs.count
        return count > 1 ? "\(count) Tabs" : "Tabs"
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

