import SwiftUI
import WebKit

/// The page, inset in a coloured frame like Arc, with the glass address bar floating over it.
struct RootView: View {
    @Bindable var model: AppModel

    /// Width of the frame around the page.
    static let inset: CGFloat = 8
    static let cornerRadius: CGFloat = 12
    /// Room kept free under the end of a page, so a site's footer clears the input.
    static let bottomSpace: CGFloat = 84
    /// What the bar needs with its longest list open.
    static let barRoom: CGFloat = 450

    @State private var windowWidth: CGFloat = 1200
    @State private var windowHeight: CGFloat = 800
    @State private var pageSize = CGSize.zero
    /// The hidden list of tabs, out for a moment because the pointer went to the window's edge.
    @State private var isPeeking = false
    @State private var peekTask: Task<Void, Never>?

    var body: some View {
        ZStack(alignment: .bottom) {
            let tab = model.browser.active
            let tint = model.isPrivate ? Color(white: 0.13) : tab.isBlank ? nil : tab.themeColor
            // The list of tabs takes this much from the page's left side.
            // Never so wide that the page has no room for the input.
            let widest = max(TabsSidebar.widths.lowerBound, windowWidth - TabsSidebar.pageMinimum)
            let listWidth = min(model.tabsWidth, widest)
            let side: CGFloat = model.showsTabs ? listWidth : 0
            WindowFrame(tint: tint)
                .ignoresSafeArea()

            if model.showsTabs {
                TabsSidebar(model: model, tint: tint, width: listWidth)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .ignoresSafeArea()
                    // The page slides aside; the list's own lines fade in upwards (see TabsSidebar).
                    // On the way out the list fades quickly, ahead of the page sliding back.
                    .transition(.asymmetric(insertion: .identity, removal: .opacity.animation(.easeOut(duration: 0.12))))
                    // Fixed layers: without them a view being removed drops behind the frame at once.
                    .zIndex(1)
            }

            Group {
                if tab.isBlank {
                    StartPage(model: model)
                } else if let page = tab.webView {
                    PageView(webView: page, bottomSpace: Self.bottomSpace)
                        // The page blurs and fades into its own colour under the bar, as in Safari on iPhone.
                        .overlay(alignment: .bottom) {
                            BottomFade(compact: tab.isScrolledDown, color: tab.bottomColor)
                                .padding(.leading, tab.dock.leading)
                                .padding(.trailing, tab.dock.trailing)
                                .padding(.bottom, tab.dock.bottom)
                        }
                        .overlay {
                            if let problem = tab.problem {
                                PageProblemView(problem: problem, tab: tab).transition(.opacity)
                            }
                        }
                }
            }
            .id(tab.id)
            .transition(.opacity)
            .clipShape(.rect(cornerRadius: Self.cornerRadius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous)
                    .strokeBorder(.white.opacity(0.14), lineWidth: 1)
                    .allowsHitTesting(false)
            }
            .shadow(color: .black.opacity(0.22), radius: 8, y: 2)
            .overlay(alignment: .bottomLeading) {
                LinkTarget(link: tab.problem == nil && !tab.isBlank ? tab.link : nil,
                           // Beside the bar, not under it.
                           width: max(170, (pageSize.width - AddressBar.restingWidth) / 2 - 24))
            }
            // Saved passwords and passkeys under the sign-in field that has focus.
            .overlay(alignment: .topLeading) { AutofillMenuView(tabID: tab.id) }
            .onGeometryChange(for: CGSize.self) { $0.size } action: { pageSize = $0 }
            // As a phone or tablet shows it: that size, or as much of it as fits.
            .frame(maxWidth: tab.device?.size.width ?? .infinity, maxHeight: tab.device?.size.height ?? .infinity)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .overlay(alignment: .topLeading) {
                if let device = tab.device { DevicePill(tab: tab, device: device, size: pageSize).padding(6) }
            }
            .padding(Self.inset)
            .padding(.leading, side)
            .ignoresSafeArea()
            .zIndex(2)

            // Centred over the page, not the window.
            AddressBar(model: model)
                // Above the docked inspector, but never so high that its list leaves the window.
                .padding(.bottom, 28 + Self.inset + min(tab.dock.bottom, max(0, windowHeight - Self.barRoom)))
                .padding(.leading, side + tab.dock.leading)
                .padding(.trailing, tab.dock.trailing)
                .zIndex(3)

            if model.showsTabs {
                // In the gap between the list and the page.
                TabsResizer(model: model, width: listWidth, limit: widest)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, side - 2)
                    .ignoresSafeArea()
                    .transition(.identity)
                    .zIndex(4)
            } else {
                peek(tint: tint, width: listWidth).zIndex(5)
            }

            if let section = model.library {
                library(section).zIndex(6)
            }
        }
        .frame(minWidth: Windows.minimum.width, minHeight: Windows.minimum.height)
        .onGeometryChange(for: CGSize.self) { $0.size } action: { windowWidth = $0.width; windowHeight = $0.height }
        .onChange(of: model.browser.active.displayTitle, initial: true) { _, title in
            // For the Window menu and Mission Control; the window itself shows no title.
            Windows.shared.window(of: model)?.title = title
        }
        .onExitCommand { model.cancel() }
        .onAppear { [model] in
            #if DEBUG
            // `-selfTestURL https://…` loads a page and logs what the password manager sees on it.
            if let url = UserDefaults.standard.string(forKey: "selfTestURL").flatMap(URL.init(string:)) {
                Task { await Self.selfTest(url, model: model) }
            }
            #endif
        }
        .followsPages(model)
        .onChange(of: model.bar.isOpen) { _, isOpen in if !isOpen { givePageKeyboard() } }
        .onChange(of: model.browser.active.id) { givePageKeyboard() }
        .animation(.easeInOut(duration: 0.25), value: model.browser.active.id)
        .animation(.easeInOut(duration: 0.25), value: model.browser.active.isBlank)
        .animation(.snappy(duration: 0.24), value: model.library)
        .animation(.snappy(duration: 0.22), value: isPeeking)
    }

    /// Gives the keyboard back to the page after the bar closed or another tab came to the front,
    /// unless something else has it by then.
    private func givePageKeyboard() {
        DispatchQueue.main.async {
            guard !model.bar.isOpen, !model.find.isOpen, model.library == nil, model.browser.active.questions.isEmpty,
                  let page = model.browser.active.webView, let window = page.window else { return }
            let holder = window.firstResponder
            // The bar's field may still be fading out.
            guard holder === window || (holder as? NSTextView)?.delegate is AddressField.Field else { return }
            window.makeFirstResponder(page)
        }
    }

    /// The tabs while the list is hidden: move the pointer to the window's left edge.
    @ViewBuilder
    private func peek(tint: Color?, width: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            Color.clear
                .frame(width: Self.inset)
                .frame(maxHeight: .infinity)
                .contentShape(.rect)
                .onHover { hover($0) }
            if isPeeking {
                TabsSidebar(model: model, tint: tint, width: width)
                    .padding(.trailing, Self.inset)
                    .frame(maxHeight: .infinity, alignment: .top)
                    .background(WindowFrame(tint: tint))
                    .clipShape(.rect(cornerRadius: Self.cornerRadius, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous)
                            .strokeBorder(.white.opacity(0.16), lineWidth: 1)
                            .allowsHitTesting(false)
                    }
                    .shadow(color: .black.opacity(0.35), radius: 24, x: 4, y: 6)
                    .padding(Self.inset)
                    .contentShape(.rect)
                    .onHover { hover($0) }
                    .transition(.move(edge: .leading).combined(with: .opacity))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .ignoresSafeArea()
    }

    /// Opens after a moment, so crossing the edge on the way elsewhere does nothing, and stays
    /// a moment longer than the pointer.
    private func hover(_ inside: Bool) {
        peekTask?.cancel()
        guard inside != isPeeking else { return }
        peekTask = Task {
            try? await Task.sleep(for: .milliseconds(inside ? 90 : 280))
            if !Task.isCancelled { isPeeking = inside }
        }
    }

    /// History and bookmarks, over a dimmed page.
    private func library(_ section: LibrarySection) -> some View {
        ZStack {
            Color.black.opacity(0.28)
                .ignoresSafeArea()
                .onTapGesture { model.library = nil }
            LibraryView(model: model, section: Binding(get: { model.library ?? section }, set: { model.library = $0 })) { model.library = nil }
                .frame(maxWidth: 720, maxHeight: 620)
                .background(.regularMaterial, in: .rect(cornerRadius: 22, style: .continuous))
                .clipShape(.rect(cornerRadius: 22, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(.white.opacity(0.18), lineWidth: 1) }
                .shadow(color: .black.opacity(0.35), radius: 40, y: 14)
                .padding(40)
                .transition(.scale(0.97).combined(with: .opacity))
        }
        .transition(.opacity)
    }
}

#if DEBUG
extension RootView {
    static func selfTest(_ url: URL, model: AppModel) async {
        try? await Task.sleep(for: .seconds(2))
        model.browser.active.load(url)
        try? await Task.sleep(for: .seconds(5))
        let tab = model.browser.active
        let fields = try? await tab.run(
            "return JSON.stringify(window.__brauserPasswords ? window.__brauserPasswords.probe() : 'no autofill script')"
        )
        NSLog("Brauser self-test \(url.absoluteString): fields \(String(describing: fields))")
        // `-selfTestJS "…"`: runs this (it may `await`) on the page, in the page's world, and logs what it returns.
        if let script = UserDefaults.standard.string(forKey: "selfTestJS") {
            let value: Any?
            do { value = try await tab.run(script, in: .page) } catch { value = "error: \(error)" }
            NSLog("Brauser self-test JS: \(String(describing: value))")
        }
        // `-selfTestAction inspector`: runs one of the bar's actions and logs what it did to the page.
        if let action = UserDefaults.standard.string(forKey: "selfTestAction").flatMap(BrowserAction.init) {
            model.perform(action)
            try? await Task.sleep(for: .seconds(3))
            NSLog("Brauser self-test action \(action.rawValue): inspector \(Inspector.isVisible(tab)), dock \(tab.dock), page \(String(describing: tab.webView?.frame))")
        }
        try? await Task.sleep(for: .seconds(2))
        let vault = PasswordVault.shared
        NSLog("Brauser self-test vault: \(vault.logins.count) logins, \(vault.passkeys.count) passkeys, problem \(vault.problem ?? "none"), menu \(Autofill.shared.menu.map { "\($0.kind) \($0.items.count) items at \($0.field)" } ?? "none"), offer \(String(describing: Autofill.shared.offer))")
    }
}
#endif

/// Where the link under the pointer goes, in the page's corner. It waits a moment, so moving
/// across a page full of links doesn't flicker.
private struct LinkTarget: View {
    let link: String?
    let width: CGFloat
    @State private var shown: String?

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            if let shown {
                Text(shown)
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .padding(.horizontal, 11)
                    .frame(height: 26)
                    .background(.regularMaterial, in: .capsule)
                    .overlay { Capsule().strokeBorder(.primary.opacity(0.1), lineWidth: 1) }
                    .frame(maxWidth: width, alignment: .leading)
                    .padding(10)
                    .transition(.opacity)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .animation(.easeOut(duration: 0.12), value: shown)
        .task(id: link) {
            try? await Task.sleep(for: .milliseconds(link == nil ? 120 : shown == nil ? 160 : 0))
            if !Task.isCancelled { shown = link }
        }
    }
}

/// The border around the page. It takes the site's theme colour when there is one,
/// otherwise Brauser's own gradient. Dragging it moves the window.
struct WindowFrame: View {
    let tint: Color?

    var body: some View {
        ZStack {
            MeshGradient(
                width: 3, height: 3,
                points: [[0, 0], [0.5, 0], [1, 0], [0, 0.5], [0.55, 0.45], [1, 0.5], [0, 1], [0.5, 1], [1, 1]],
                colors: Backdrop.colors
            )
            if let tint {
                tint.transition(.opacity)
            } else {
                // Slightly darker than the start page so the border still reads.
                Color.black.opacity(0.22)
            }
            // A soft sheen so a flat theme colour still reads as a surface.
            LinearGradient(colors: [.white.opacity(0.14), .clear, .black.opacity(0.12)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
        }
        .animation(.easeInOut(duration: 0.4), value: tint)
        .gesture(WindowDragGesture())
    }
}
