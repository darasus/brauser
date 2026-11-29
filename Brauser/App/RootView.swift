import SwiftUI
import WebKit

/// Full-screen page with the glass prompt floating over it.
struct RootView: View {
    @Bindable var model: AppModel

    var body: some View {
        ZStack(alignment: .bottom) {
            let tab = model.browser.active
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
            .ignoresSafeArea()
            .transition(.opacity)

            GlassPrompt(model: model)
                .padding(.bottom, 28)
        }
        .frame(minWidth: 800, minHeight: 560)
        .background(WindowConfigurator())
        .onExitCommand { model.cancel() }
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

/// Makes the window edge-to-edge and opens it in full screen.
private struct WindowConfigurator: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { ConfiguringView() }
    func updateNSView(_ nsView: NSView, context: Context) {}

    final class ConfiguringView: NSView {
        private var configured = false

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window, !configured else { return }
            configured = true
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.styleMask.insert(.fullSizeContentView)
            window.isMovableByWindowBackground = false
            window.collectionBehavior.insert(.fullScreenPrimary)
            if !UserDefaults.standard.bool(forKey: "startWindowed"), !window.styleMask.contains(.fullScreen) {
                DispatchQueue.main.async { window.toggleFullScreen(nil) }
            }
        }
    }
}
