import SwiftUI
import WebKit

/// The page, inset in a coloured frame like Arc, with the glass prompt floating over it.
struct RootView: View {
    @Bindable var model: AppModel

    /// Width of the frame around the page.
    static let inset: CGFloat = 8
    static let cornerRadius: CGFloat = 12

    var body: some View {
        ZStack(alignment: .bottom) {
            let tab = model.browser.active
            WindowFrame(tint: tab.isBlank ? nil : tab.page.themeColor)
                .ignoresSafeArea()

            Group {
                if tab.isBlank {
                    StartPage(model: model)
                } else {
                    WebView(tab.page)
                        .webViewBackForwardNavigationGestures(.enabled)
                        .webViewMagnificationGestures(.enabled)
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
            .padding(Self.inset)
            .ignoresSafeArea()

            GlassPrompt(model: model)
                .padding(.bottom, 28 + Self.inset)
        }
        .frame(minWidth: 800, minHeight: 560)
        .background(WindowConfigurator())
        .onExitCommand { model.cancel() }
        .onAppear { [model] in
            model.optionTap.start { [weak model] in model?.pressedSpeakKey() }
            // `-autoListen YES` starts listening at launch (handy for testing).
            if UserDefaults.standard.bool(forKey: "autoListen") { model.startLive(microphone: true) }
        }
        .onChange(of: model.browser.active.page.url) { _, _ in
            model.runner.pageChanged()
            model.browser.active.labelsShown = false
            model.sendPageContext()
        }
        .onChange(of: model.browser.active.page.title) { _, _ in model.sendPageContext() }
        .onChange(of: model.browser.active.id) { _, _ in model.sendPageContext() }
        .animation(.easeInOut(duration: 0.25), value: model.browser.active.id)
        .animation(.easeInOut(duration: 0.25), value: model.browser.active.isBlank)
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
                colors: [
                    Color(red: 0.16, green: 0.20, blue: 0.52), Color(red: 0.42, green: 0.25, blue: 0.70), Color(red: 0.86, green: 0.38, blue: 0.56),
                    Color(red: 0.10, green: 0.45, blue: 0.72), Color(red: 0.55, green: 0.48, blue: 0.92), Color(red: 0.98, green: 0.60, blue: 0.45),
                    Color(red: 0.05, green: 0.28, blue: 0.45), Color(red: 0.20, green: 0.62, blue: 0.75), Color(red: 0.95, green: 0.78, blue: 0.55),
                ]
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

/// Makes the window edge-to-edge, hides the traffic lights, and opens it in full screen.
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

            if !UserDefaults.standard.bool(forKey: "startWindowed"), !window.styleMask.contains(.fullScreen) {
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
