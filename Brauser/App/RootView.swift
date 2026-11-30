import SwiftUI
import WebKit

/// The page, inset in a coloured frame like Arc, with the glass prompt floating over it.
struct RootView: View {
    @Bindable var model: AppModel

    /// Width of the frame around the page.
    static let inset: CGFloat = 8
    static let cornerRadius: CGFloat = 12
    /// Room kept free under the end of a page, so a site's footer clears the input.
    static let bottomSpace: CGFloat = 84

    @State private var windowWidth: CGFloat = 1200

    var body: some View {
        ZStack(alignment: .bottom) {
            let tab = model.browser.active
            let tint = tab.isBlank ? nil : tab.page.themeColor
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
                } else {
                    WebView(tab.page)
                        .webViewBackForwardNavigationGestures(.enabled)
                        .webViewMagnificationGestures(.enabled)
                        // The page blurs and fades into its own colour under the input, as in Safari on iPhone.
                        .overlay(alignment: .bottom) { BottomFade(compact: tab.isScrolledDown, color: tab.bottomColor) }
                        .task(id: tab.id) { await tab.reserveBottomSpace(Self.bottomSpace) }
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
            // Saved passwords and passkeys under the sign-in field that has focus.
            .overlay(alignment: .topLeading) { AutofillMenuView(tabID: tab.id) }
            .padding(Self.inset)
            .padding(.leading, side)
            .ignoresSafeArea()
            .zIndex(2)

            // Centred over the page, not the window.
            GlassPrompt(model: model)
                .padding(.bottom, 28 + Self.inset)
                .padding(.leading, side)
                .zIndex(3)

            if model.showsTabs {
                // In the gap between the list and the page.
                TabsResizer(model: model, width: listWidth, limit: widest)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, side - 2)
                    .ignoresSafeArea()
                    .transition(.identity)
                    .zIndex(4)
            }
        }
        .frame(minWidth: 860, minHeight: 560)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { windowWidth = $0 }
        .background(WindowConfigurator())
        .onExitCommand { model.cancel() }
        .onAppear { [model] in
            model.optionTap.start { [weak model] in model?.pressedSpeakKey() }
            // `-autoListen YES` starts listening at launch (handy for testing).
            if UserDefaults.standard.bool(forKey: "autoListen") { model.startLive(microphone: true) }
            #if DEBUG
            // `-selfTestURL https://…` loads a page and logs what the password manager sees on it.
            if let url = UserDefaults.standard.string(forKey: "selfTestURL").flatMap(URL.init(string:)) {
                Task { await Self.selfTest(url, model: model) }
            }
            #endif
        }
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
        .animation(.easeInOut(duration: 0.25), value: model.browser.active.id)
        .animation(.easeInOut(duration: 0.25), value: model.browser.active.isBlank)
    }
}

#if DEBUG
extension RootView {
    static func selfTest(_ url: URL, model: AppModel) async {
        try? await Task.sleep(for: .seconds(2))
        model.browser.load(url)
        try? await Task.sleep(for: .seconds(5))
        let page = model.browser.active.page
        let fields = try? await page.callJavaScript(
            "return JSON.stringify(window.__brauserPasswords ? window.__brauserPasswords.probe() : 'no autofill script')",
            contentWorld: PageBridge.world
        )
        NSLog("Brauser self-test \(url.absoluteString): fields \(String(describing: fields))")
        // `-selfTestJS "…"`: runs this (it may `await`) on the page, in the page's world, and logs what it returns.
        if let script = UserDefaults.standard.string(forKey: "selfTestJS") {
            let value: Any?
            do { value = try await page.callJavaScript(script) } catch { value = "error: \(error)" }
            NSLog("Brauser self-test JS: \(String(describing: value))")
        }
        try? await Task.sleep(for: .seconds(2))
        let vault = PasswordVault.shared
        NSLog("Brauser self-test vault: \(vault.logins.count) logins, \(vault.passkeys.count) passkeys, problem \(vault.problem ?? "none"), menu \(Autofill.shared.menu.map { "\($0.kind) \($0.items.count) items at \($0.field)" } ?? "none"), offer \(String(describing: Autofill.shared.offer))")
    }
}
#endif

/// A soft edge at the bottom of the page: the page blurs and fades out under the input.
/// The blur grows in towards the bottom, like iOS's scroll edge effect.
private struct BottomFade: View {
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

/// The border around the page. It takes the site's theme colour when there is one,
/// otherwise Brauser's own gradient. Dragging it moves the window.
private struct WindowFrame: View {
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

/// Makes the window edge-to-edge and hides the traffic lights.
private struct WindowConfigurator: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { ConfiguringView() }
    func updateNSView(_ nsView: NSView, context: Context) {}

    final class ConfiguringView: NSView {
        private var configured = false
        private var observers: [NSObjectProtocol] = []

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window, !configured else { return }
            configured = true
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.styleMask.insert(.fullSizeContentView)
            window.collectionBehavior.insert(.fullScreenPrimary)
            hideTrafficLights(window)

            // AppKit brings the buttons back around full screen changes and resizes.
            for name in [NSWindow.didEnterFullScreenNotification, NSWindow.didExitFullScreenNotification,
                         NSWindow.didResizeNotification, NSWindow.didBecomeKeyNotification] {
                observers.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { note in
                    guard let window = note.object as? NSWindow else { return }
                    MainActor.assumeIsolated { Self.hide(window) }
                })
            }

            // Opens as a normal window; ⌃⌘F (or the green-button menu) still goes full screen.
            // `-startFullScreen YES` opens it in full screen.
            if UserDefaults.standard.bool(forKey: "startFullScreen"), !window.styleMask.contains(.fullScreen) {
                DispatchQueue.main.async { window.toggleFullScreen(nil) }
            }
        }

        private func hideTrafficLights(_ window: NSWindow) { Self.hide(window) }

        private static func hide(_ window: NSWindow) {
            for kind: NSWindow.ButtonType in [.closeButton, .miniaturizeButton, .zoomButton] {
                window.standardWindowButton(kind)?.isHidden = true
            }
        }
    }
}
