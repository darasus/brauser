import SwiftUI

/// The one control over the page: a glass bar with where you are. Click it, or press ⌘L, to go
/// somewhere else; the list of what you may mean grows out of it, and so do cards for
/// questions, downloads and passwords. While you read, it shrinks to the site's name.
struct AddressBar: View {
    @Bindable var model: AppModel
    @Namespace private var glass
    /// Where the visible pieces are (bar, list, card), in the bar's own space.
    /// A click outside all of them closes the bar, even inside the box around them.
    @State private var hitAreas: [String: CGRect] = [:]
    /// Width of the site's name in the small pill.
    @State private var siteWidth: CGFloat = 150
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The widest the bar gets.
    static let width: CGFloat = 600
    static let restingWidth: CGFloat = 440

    private var spring: Animation { reduceMotion ? .easeOut(duration: 0.15) : .spring(response: 0.34, dampingFraction: 0.86) }

    var body: some View {
        let tab = model.browser.active
        GlassEffectContainer(spacing: 6) {
            VStack(spacing: 10) {
                above
                bar.hitArea("bar", in: $hitAreas)
            }
            .coordinateSpace(.named(BarSpace.name))
            .background(OutsideClick(isActive: model.bar.isOpen, areas: Array(hitAreas.values)) { model.bar.close() })
        }
        // The bar is always light, frosted glass with dark text, also in dark mode.
        .environment(\.colorScheme, .light)
        .animation(spring, value: model.bar.isOpen)
        .animation(spring, value: model.find.isOpen)
        .animation(spring, value: model.bar.rows.count)
        .animation(spring, value: model.bar.isUntouched)
        .animation(spring, value: model.card)
        .animation(spring, value: tab.questions.first?.id)
        .animation(spring, value: Autofill.shared.offer(for: model.browser))
        .animation(spring, value: Autofill.shared.choice(for: model.browser))
        .animation(spring, value: model.status)
        .animation(spring, value: Downloads.shared.highlight?.id)
        .animation(spring, value: Downloads.shared.highlight?.state)
    }

    // MARK: Above the bar

    /// One thing at a time, most urgent first.
    @ViewBuilder
    private var above: some View {
        let tab = model.browser.active
        if let choice = Autofill.shared.choice(for: model.browser) {
            PasskeyChoiceCard(choice: choice).modifier(CardGlass(id: "passkeys", width: 460, glass: glass, areas: $hitAreas))
        } else if let question = tab.questions.first {
            PageQuestionCard(question: question, tab: tab)
                .id(question.id)
                .modifier(CardGlass(id: "question", width: 460, glass: glass, areas: $hitAreas))
        } else if let offer = Autofill.shared.offer(for: model.browser) {
            SaveOfferCard(offer: offer).modifier(CardGlass(id: "save", width: 460, glass: glass, areas: $hitAreas))
        } else if model.bar.isOpen {
            if !model.bar.rows.isEmpty {
                SuggestionList(bar: model.bar)
                    .modifier(CardGlass(id: "suggestions", width: Self.width, glass: glass, areas: $hitAreas))
            } else if model.bar.isUntouched, model.bar.destination == .thisTab, !model.browser.active.isBlank {
                PageActions(model: model, glass: glass)
                    .hitArea("actions", in: $hitAreas)
                    .transition(.blurReplace.combined(with: .scale(0.85, anchor: .bottom)))
            }
        } else if let card = model.card {
            CardView(card: card, model: model).modifier(CardGlass(id: "card", width: 560, glass: glass, areas: $hitAreas))
        } else if let item = Downloads.shared.highlight {
            DownloadPill(item: item, model: model)
                .glassEffect(.readable.interactive(), in: .capsule)
                .glassEffectID("download", in: glass)
                .transition(.blurReplace.combined(with: .scale(0.85, anchor: .bottom)))
        }
    }

    // MARK: The bar

    /// Scrolled down to read with nothing going on: a small pill with the site's name.
    private var isCompact: Bool {
        BarLine.current(model) == .idle && model.card == nil && model.browser.active.isScrolledDown && !model.browser.active.isBlank
    }

    /// The page is on this computer; while typing, the page Return would open.
    private var goesLocal: Bool {
        let bar = model.bar
        if bar.isOpen, !bar.isUntouched || bar.destination == .newTab { return bar.opensLocal }
        return Address.isLocal(model.browser.active.address)
    }

    private var bar: some View {
        let compact = isCompact
        let tab = model.browser.active
        let width = model.bar.isOpen ? Self.width : Self.restingWidth
        let isLocal = DevMode.shared.isOn && goesLocal
        // Both faces are always there and cross over each other: the full one eases back and
        // softens while the site's name sharpens in the same place. Nothing is swapped in or out,
        // and the bar is never empty.
        return ZStack {
            Group {
                if model.bar.isOpen {
                    HStack(spacing: 10) {
                        Image(systemName: model.bar.destination == .newTab ? "plus" : "magnifyingglass")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 18)
                        AddressField(bar: model.bar)
                    }
                    .padding(.horizontal, 19)
                    .transition(.opacity)
                } else if model.find.isOpen {
                    FindBar(find: model.find).transition(.opacity)
                } else {
                    RestingBar(model: model, hovered: hovered && !compact).transition(.opacity)
                }
            }
            .frame(width: width, height: 48)
            .scaleEffect(compact ? 0.72 : 1)
            .blur(radius: compact ? 4 : 0)
            .opacity(compact ? 0 : 1)
            .allowsHitTesting(!compact)
            .animation(compact ? .easeOut(duration: 0.22) : .promptReshape, value: compact)

            CompactSite(host: tab.host, local: isLocal ? tab.address : nil)
                .fixedSize()
                .opensBar(model)
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { siteWidth = $0 }
                .scaleEffect(compact ? 1 : 1.18)
                .blur(radius: compact ? 0 : 4)
                .opacity(compact ? 1 : 0)
                .animation(compact ? .promptReshape : .easeOut(duration: 0.16), value: compact)
        }
        .frame(width: compact ? min(max(siteWidth + 48, 120), 320) : width, height: compact ? 32 : 48)
        .clipShape(.capsule)
        .overlay {
            Capsule().strokeBorder(DevMode.color, lineWidth: 2)
                .opacity(isLocal ? 1 : 0)
                .animation(.easeOut(duration: 0.2), value: isLocal)
                .allowsHitTesting(false)
        }
        .overlay { LoadingRing(progress: tab.progress, isLoading: tab.isLoading) }
        .contentShape(.capsule)
        .onTapGesture { if !model.bar.isOpen, !model.find.isOpen { model.bar.open() } }
        .onHover { hovered = $0 }
        .glassEffect((isLocal ? Glass.local : .readable).interactive(), in: .capsule)
        .glassEffectID("bar", in: glass)
        // Settles a little lower while small, like Safari's collapsed bar.
        .offset(y: compact ? 14 : 0)
        // A slot that never changes size. The bar reshapes inside it, around its own centre,
        // so nothing outside has to move: if the layout around it moved instead, that move
        // would not be animated and the bar would jump sideways before changing size.
        .frame(width: Self.width, height: 48, alignment: .bottom)
        .animation(reduceMotion ? .easeOut(duration: 0.15) : .promptReshape, value: compact)
    }
}

// MARK: - Pieces

/// A card that grows out of the bar.
private struct CardGlass: ViewModifier {
    let id: String
    let width: CGFloat
    let glass: Namespace.ID
    @Binding var areas: [String: CGRect]

    func body(content: Content) -> some View {
        content
            .frame(maxWidth: width)
            .hitArea(id, in: $areas)
            .glassEffect(.readable, in: .rect(cornerRadius: id == "suggestions" ? 20 : 26))
            .glassEffectID("card", in: glass)
            .transition(.blurReplace.combined(with: .scale(0.95, anchor: .bottom)))
    }
}

/// The bar while nobody types: the site in the middle, reload at the end, and the rest when
/// the pointer comes near.
private struct RestingBar: View {
    let model: AppModel
    let hovered: Bool

    var body: some View {
        let tab = model.browser.active
        ZStack {
            SiteLabel(model: model).padding(.horizontal, 84)
            HStack(spacing: 2) {
                if !tab.isBlank {
                    Group {
                        BarButton("Back", "chevron.backward", enabled: tab.canGoBack || tab.problem?.replacedPage == true) { tab.goBack() }
                        BarButton("Forward", "chevron.forward", enabled: tab.canGoForward) { tab.goForward() }
                    }
                    .opacity(hovered ? 1 : 0)
                    Spacer()
                    MoreMenu(model: model).opacity(hovered ? 1 : 0)
                    if tab.isLoading {
                        BarButton("Stop", "xmark") { tab.stop() }
                    } else {
                        BarButton("Reload", "arrow.clockwise") { tab.reload() }
                    }
                }
            }
            .padding(.horizontal, 9)
        }
        .animation(.easeOut(duration: 0.15), value: hovered)
    }
}

struct BarButton: View {
    let title: String
    let icon: String
    var enabled = true
    let action: () -> Void
    @State private var hovered = false

    init(_ title: String, _ icon: String, enabled: Bool = true, action: @escaping () -> Void) {
        self.title = title
        self.icon = icon
        self.enabled = enabled
        self.action = action
    }

    var body: some View {
        Button(action: action) { BarIcon(icon: icon, hovered: hovered && enabled) }
            .buttonStyle(.plain)
            .focusable(false)
            .disabled(!enabled)
            .opacity(enabled ? 1 : 0.35)
            .onHover { hovered = $0 }
            .help(title)
            .accessibilityLabel(title)
    }
}

struct BarIcon: View {
    let icon: String
    var hovered = false

    var body: some View {
        Image(systemName: icon)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(.primary.opacity(0.7))
            .frame(width: 32, height: 32)
            .background(.primary.opacity(hovered ? 0.09 : 0), in: .circle)
            .contentShape(.circle)
    }
}

/// Everything else for this page, out of sight until asked for.
private struct MoreMenu: View {
    let model: AppModel

    var body: some View {
        Menu {
            Button(model.isBookmarked ? "Remove Bookmark" : "Bookmark This Page", systemImage: model.isBookmarked ? "bookmark.fill" : "bookmark") {
                model.perform(.addBookmark)
            }
            Button("Copy Link", systemImage: "link") { model.perform(.copyLink) }
            if let url = model.browser.active.address { ShareLink(item: url) }
            Divider()
            Button("Find on Page", systemImage: "text.magnifyingglass") { model.perform(.find) }
            Button("Print…", systemImage: "printer") { model.perform(.printPage) }
            Divider()
            if DevMode.shared.isOn {
                Button("Web Inspector", systemImage: "curlybraces") { model.perform(.inspector) }
                Menu("Page Size", systemImage: "iphone") { DeviceSizes(tab: model.browser.active) }
                Divider()
            }
            Button("History", systemImage: "clock") { model.perform(.history) }
            Button("Bookmarks", systemImage: "book") { model.perform(.bookmarks) }
            Button("Downloads", systemImage: "arrow.down.circle") { model.perform(.downloads) }
        } label: { BarIcon(icon: "ellipsis") }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("More")
            .accessibilityLabel("More")
    }
}

/// The shrunken bar while reading: just where you are, like Safari on iPhone.
private struct CompactSite: View {
    let host: String
    /// Set for a page on this computer, in Developer Mode.
    var local: URL?

    var body: some View {
        HStack(spacing: 5) {
            Text(host.isEmpty ? "Brauser" : host)
            if let local { PortBadge(url: local, size: 10) }
        }
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(.primary.opacity(0.75))
            .lineLimit(1)
            .truncationMode(.middle)
            .allowsHitTesting(false)
    }
}

/// What you may want with this page instead, before anything is typed.
private struct PageActions: View {
    let model: AppModel
    let glass: Namespace.ID

    var body: some View {
        let count = model.browser.tabs.count
        HStack(spacing: 10) {
            chip(.copyLink)
            chip(.addBookmark, model.isBookmarked ? "Bookmarked" : "Bookmark", model.isBookmarked ? "bookmark.fill" : "bookmark")
            chip(.toggleTabs, model.showsTabs ? "Hide Tabs" : count > 1 ? "\(count) Tabs" : "Tabs")
            if !Downloads.shared.items.isEmpty { chip(.downloads) }
        }
    }

    private func chip(_ action: BrowserAction, _ title: String? = nil, _ icon: String? = nil) -> some View {
        Button { model.perform(action) } label: { ChipLabel(title: title ?? action.title, icon: icon ?? action.icon) }
            .chip(id: action.rawValue, in: glass)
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

private enum BarSpace {
    nonisolated static let name = "bar"
}

private extension View {
    /// Records this view's frame in the bar's space under `id`, while it's on screen.
    func hitArea(_ id: String, in areas: Binding<[String: CGRect]>) -> some View {
        onGeometryChange(for: CGRect.self) { $0.frame(in: .named(BarSpace.name)) } action: { areas.wrappedValue[id] = $0 }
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

