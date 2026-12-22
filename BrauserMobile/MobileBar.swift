import SwiftUI

/// The bar at the bottom: the glass address bar. Tap it to type, and a row of actions
/// appears above it. Cards for downloads and saving a password grow out of it, as on the Mac.
struct MobileBar: View {
    @Bindable var model: AppModel
    @Binding var sheet: MobileSheet?
    @Namespace private var glass
    @FocusState private var fieldFocused: Bool

    private let spring = Animation.spring(response: 0.42, dampingFraction: 0.82)

    private var line: BarLine { BarLine.current(model) }

    /// Scrolled down to read with nothing going on: a small pill with the site's name.
    private var isCompact: Bool {
        line == .idle && model.card == nil && model.browser.active.isScrolledDown && !model.browser.active.isBlank
    }

    var body: some View {
        let compact = isCompact
        GlassEffectContainer(spacing: 6) {
            VStack(spacing: 10) {
                if let choice = Autofill.shared.choice(for: model.browser) {
                    PasskeyChoiceCard(choice: choice).card(in: glass)
                } else if let offer = Autofill.shared.offer(for: model.browser) {
                    SaveOfferCard(offer: offer).card(in: glass)
                } else if let question = model.browser.active.questions.first {
                    PageQuestionCard(question: question, tab: model.browser.active).id(question.id).card(in: glass)
                } else if let card = model.card {
                    CardView(card: card, model: model).card(in: glass)
                } else if model.bar.isOpen {
                    if model.bar.isUntouched {
                        MobileActions(model: model, sheet: $sheet, glass: glass)
                            .transition(.blurReplace.combined(with: .scale(0.9, anchor: .bottom)))
                    }
                    if !model.bar.rows.isEmpty { SuggestionList(bar: model.bar).card(in: glass) }
                } else if let item = Downloads.shared.highlight {
                    DownloadPill(item: item, model: model)
                        .glassEffect(.readable.interactive(), in: .capsule)
                        .glassEffectID("download", in: glass)
                        .transition(.blurReplace.combined(with: .scale(0.9, anchor: .bottom)))
                }
                capsule(compact: compact)
            }
        }
        // On an iPad the bar stays the width of a phone's, in the middle.
        .frame(maxWidth: 640)
        .padding(.horizontal, 12)
        .padding(.bottom, compact ? 0 : 6)
        // The bar is always light, frosted glass with dark text, also in dark mode.
        .environment(\.colorScheme, .light)
        .animation(spring, value: model.bar.isOpen)
        .animation(spring, value: model.card)
        .animation(spring, value: model.browser.active.questions.first?.id)
        .animation(spring, value: Autofill.shared.offer(for: model.browser))
        .animation(spring, value: Autofill.shared.choice(for: model.browser))
        .animation(spring, value: model.status)
        .animation(spring, value: Downloads.shared.highlight?.id)
        .animation(spring, value: Downloads.shared.highlight?.state)
        .animation(.promptReshape, value: compact)
        .onChange(of: model.bar.isOpen) { _, open in
            fieldFocused = open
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
                    .opensBar(model)
                    .transition(.blurReplace)
            } else {
                content
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .transition(.blurReplace)
            }
        }
        .padding(.horizontal, compact ? 16 : 18)
        .frame(height: compact ? 32 : 48)
        .frame(maxWidth: compact ? 260 : .infinity)
        .fixedSize(horizontal: compact, vertical: false)
        .contentShape(.capsule)
        .onTapGesture {
            if !model.bar.isOpen { model.bar.open() }
        }
        .glassEffect(.readable.interactive(), in: .capsule)
        .glassEffectID("capsule", in: glass)
        // Over a white page, white glass needs a little shadow to be seen at all.
        .shadow(color: .black.opacity(0.14), radius: 10, y: 3)
        .animation(.smooth(duration: 0.25), value: line)
    }

    @ViewBuilder
    private var content: some View {
        if model.bar.isOpen {
            TextField("Search or enter an address", text: Binding(get: { model.bar.display }, set: { typed($0) }))
                .textFieldStyle(.plain)
                .font(.system(size: 16, weight: .medium))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.webSearch)
                .submitLabel(.go)
                .focused($fieldFocused)
                .onSubmit { model.bar.submit() }
                .onAppear { fieldFocused = true }
                // The old address is all selected, so typing replaces it. This arrives before
                // `fieldFocused` is set, so that can't be asked here.
                .onReceive(NotificationCenter.default.publisher(for: UITextField.textDidBeginEditingNotification)) { note in
                    guard model.bar.isUntouched, let field = note.object as? UITextField else { return }
                    DispatchQueue.main.async { field.selectAll(nil) }
                }
        } else {
            SiteLabel(model: model).frame(maxWidth: .infinity)
        }
    }

    /// The phone's field doesn't fill in the rest of an address; the first line offers it.
    private func typed(_ text: String) {
        guard text != model.bar.display else { return }
        model.bar.type(text, deleting: true)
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

            if !tab.isBlank, model.bar.destination == .thisTab {
                Button { model.newTab() } label: { ChipLabel(title: "New Tab", icon: "plus") }
                    .chip(id: "newtab", in: glass)
            }

            Menu {
                if !tab.isBlank {
                    Button("Back", systemImage: "chevron.backward") { act { model.browser.active.goBack() } }
                        .disabled(!tab.canGoBack && tab.problem?.replacedPage != true)
                    Button("Forward", systemImage: "chevron.forward") { act { model.browser.active.goForward() } }
                        .disabled(!tab.canGoForward)
                    Button("Reload", systemImage: "arrow.clockwise") { act { model.browser.active.reload() } }
                    Button("Copy Link", systemImage: "link") { model.perform(.copyLink) }
                    Button("Find on Page", systemImage: "text.magnifyingglass") { model.perform(.find) }
                    Divider()
                }
                if model.canPerform(.addBookmark) {
                    Button(model.isBookmarked ? "Remove Bookmark" : "Bookmark This Page", systemImage: "bookmark") { model.perform(.addBookmark) }
                }
                if model.canPerform(.reopenTab) {
                    Button("Reopen Closed Tab", systemImage: "arrow.uturn.backward") { model.perform(.reopenTab) }
                }
                Button("History", systemImage: "clock") { model.perform(.history) }
                Button("Bookmarks", systemImage: "book") { model.perform(.bookmarks) }
                Button("Downloads", systemImage: "arrow.down.circle") { model.perform(.downloads) }
                Button("Passwords", systemImage: "key") { show(.passwords) }
            } label: { ChipLabel(title: "More", icon: "ellipsis") }
                .chip(id: "more", in: glass)
        }
    }

    /// Opens a sheet. The keyboard has to go first, or it stays up over the sheet.
    private func show(_ which: MobileSheet) {
        model.bar.close()
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        sheet = which
    }

    private func act(_ action: () -> Void) {
        model.bar.close()
        action()
    }
}
