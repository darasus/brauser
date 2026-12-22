import SwiftUI

/// The bar at the bottom: the glass input with the voice button beside it. Tap the input to
/// type, and a row of actions appears above it. Cards for questions, help, saving a password
/// and the API key grow out of it, as on the Mac.
struct MobilePrompt: View {
    @Bindable var model: AppModel
    @Binding var sheet: MobileSheet?
    @Namespace private var glass
    @FocusState private var fieldFocused: Bool

    private let spring = Animation.spring(response: 0.42, dampingFraction: 0.82)

    private var line: PromptLine { PromptLine.current(model) }

    /// Scrolled down to read with nothing going on: a small pill with the site's name.
    private var isCompact: Bool {
        line == .idle && model.card == nil && model.browser.active.isScrolledDown && !model.browser.active.isBlank
    }

    var body: some View {
        let compact = isCompact
        GlassEffectContainer(spacing: 6) {
            VStack(spacing: 10) {
                if let choice = Autofill.shared.choice {
                    PasskeyChoiceCard(choice: choice).card(in: glass)
                } else if let offer = Autofill.shared.offer {
                    SaveOfferCard(offer: offer).card(in: glass)
                } else if let card = model.card {
                    CardView(card: card, model: model).card(in: glass)
                } else if model.phase == .typing {
                    MobileActions(model: model, sheet: $sheet, glass: glass)
                        .transition(.blurReplace.combined(with: .scale(0.9, anchor: .bottom)))
                } else if let item = Downloads.shared.highlight {
                    DownloadPill(item: item, model: model)
                        .glassEffect(.readable.interactive(), in: .capsule)
                        .glassEffectID("download", in: glass)
                        .transition(.blurReplace.combined(with: .scale(0.9, anchor: .bottom)))
                }
                HStack(spacing: 10) {
                    capsule(compact: compact)
                    if !compact {
                        VoiceButton(model: model)
                            .shadow(color: .black.opacity(0.14), radius: 10, y: 3)
                            .transition(.scale(0.6).combined(with: .opacity))
                    }
                }
            }
        }
        // On an iPad the bar stays the width of a phone's, in the middle.
        .frame(maxWidth: 640)
        .padding(.horizontal, 12)
        .padding(.bottom, compact ? 0 : 6)
        // The bar is always light, frosted glass with dark text, also in dark mode.
        .environment(\.colorScheme, .light)
        .animation(spring, value: model.phase)
        .animation(spring, value: model.live.state)
        .animation(spring, value: model.card)
        .animation(spring, value: Autofill.shared.offer)
        .animation(spring, value: Autofill.shared.choice)
        .animation(spring, value: model.status)
        .animation(spring, value: Downloads.shared.highlight?.id)
        .animation(spring, value: Downloads.shared.highlight?.state)
        .animation(.promptReshape, value: compact)
        .onChange(of: model.phase) { _, phase in
            fieldFocused = phase == .typing
        }
        .onChange(of: fieldFocused) { _, focused in
            // A tap straight into the field starts typing. Losing focus doesn't end it by
            // itself: opening the More menu takes focus too, and its row has to stay.
            if focused, model.phase == .idle { model.beginTyping() }
        }
        .onChange(of: model.browser.active.id) { _, _ in
            if model.phase == .typing { fieldFocused = true }
        }
    }

    private func capsule(compact: Bool) -> some View {
        HStack(spacing: 12) {
            if compact {
                Text(model.browser.active.host.isEmpty ? "Brauser" : model.browser.active.host)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.primary.opacity(0.75))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .transition(.blurReplace)
            } else {
                content
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .transition(.blurReplace)
            }
        }
        .padding(.horizontal, compact ? 16 : 18)
        .frame(height: compact ? 32 : VoiceButton.size)
        .frame(maxWidth: compact ? 260 : .infinity)
        .fixedSize(horizontal: compact, vertical: false)
        .contentShape(.capsule)
        .onTapGesture {
            if model.phase == .idle { model.beginTyping() }
            fieldFocused = true
        }
        .glassEffect(capsuleGlass, in: .capsule)
        .glassEffectID("capsule", in: glass)
        // Over a white page, white glass needs a little shadow to be seen at all.
        .shadow(color: .black.opacity(0.14), radius: 10, y: 3)
        .animation(.smooth(duration: 0.25), value: line)
    }

    @ViewBuilder
    private var content: some View {
        switch line {
        case .typing, .idle:
            // The field is there while idle too, so a tap puts the cursor in it at once.
            ZStack(alignment: .leading) {
                if model.typedText.isEmpty { PromptPlaceholder() }
                TextField("", text: $model.typedText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 16, weight: .medium))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.webSearch)
                    .submitLabel(.go)
                    .focused($fieldFocused)
                    .onSubmit { model.submitTyped() }
                    .onAppear { if model.phase == .typing { fieldFocused = true } }
            }
        default:
            PromptLineContent(model: model, line: line)
        }
    }

    private var capsuleGlass: Glass {
        if model.live.isUserSpeaking { return .regular.tint(.red.opacity(0.45)).interactive() }
        if model.live.isVoice { return .regular.tint(.red.opacity(0.22)).interactive() }
        return .readable.interactive()
    }
}

private extension View {
    /// A card above the input: readable glass, full width.
    func card(in namespace: Namespace.ID) -> some View {
        self
            .frame(maxWidth: 520)
            .glassEffect(.readable, in: .rect(cornerRadius: 26))
            .glassEffectID("card", in: namespace)
            .transition(.blurReplace.combined(with: .scale(0.9, anchor: .bottom)))
    }
}

/// Actions that appear above the input while you type: the two you need most, and the rest
/// behind More.
private struct MobileActions: View {
    let model: AppModel
    @Binding var sheet: MobileSheet?
    let glass: Namespace.ID

    var body: some View {
        let tab = model.browser.active
        let count = model.browser.tabs.count
        HStack(spacing: 8) {
            Button { show(.tabs) } label: { ChipLabel(title: count > 1 ? "\(count) Tabs" : "Tabs", icon: "square.on.square") }
                .chip(id: "tabs", in: glass)

            if !tab.isBlank {
                Button { model.newTab() } label: { ChipLabel(title: "New Tab", icon: "plus") }
                    .chip(id: "newtab", in: glass)
            }

            Menu {
                if !tab.isBlank {
                    Button("Back", systemImage: "chevron.backward") { act(.back) }
                    Button("Forward", systemImage: "chevron.forward") { act(.forward) }
                    Button("Reload", systemImage: "arrow.clockwise") { act(.reload) }
                    Button("Copy Link", systemImage: "link") { model.copyLink() }
                    Divider()
                }
                Button("Downloads", systemImage: "arrow.down.circle") { model.showDownloads() }
                Button("Passwords", systemImage: "key") { show(.passwords) }
                Button("OpenAI API Key", systemImage: "waveform") {
                    model.endTyping()
                    model.card = .apiKey
                }
                Button("What Can I Say?", systemImage: "sparkles") { act(.help) }
            } label: { ChipLabel(title: "More", icon: "ellipsis") }
                .chip(id: "more", in: glass)
        }
    }

    /// Opens a sheet. The keyboard has to go first, or it stays up over the sheet.
    private func show(_ which: MobileSheet) {
        model.endTyping()
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        sheet = which
    }

    private func act(_ command: BrowserCommand) {
        model.endTyping()
        Task { await model.perform(command) }
    }
}
