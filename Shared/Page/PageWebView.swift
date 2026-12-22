import SwiftUI
import WebKit

/// WebKit's view, knowing which tab it belongs to: scripts and delegates that every page
/// shares find their tab through it.
final class PageWebView: WKWebView {
    weak var tab: Tab?

    #if os(macOS)
    override func setFrameSize(_ size: NSSize) {
        super.setFrameSize(size)
        measureDock()
    }

    override func setFrameOrigin(_ origin: NSPoint) {
        super.setFrameOrigin(origin)
        measureDock()
    }

    /// The Web Inspector docks by making the page smaller inside its holder.
    private func measureDock() {
        // Not in the middle of a layout: the views that read this are being laid out too.
        DispatchQueue.main.async { [weak self] in
            guard let self, let holder = superview as? PageView.Holder, let tab else { return }
            let dock = PageDock(leading: max(0, frame.minX), trailing: max(0, holder.bounds.maxX - frame.maxX), bottom: max(0, frame.minY))
            if tab.dock != dock { tab.dock = dock }
        }
    }

    /// The right-click menu: WebKit's own, with "new window" meaning a tab here and searches
    /// staying in Brauser instead of going to the default browser.
    override func willOpenMenu(_ menu: NSMenu, with event: NSEvent) {
        super.willOpenMenu(menu, with: event)
        let renamed = [
            "WKMenuItemIdentifierOpenLinkInNewWindow": "Open Link in New Tab",
            "WKMenuItemIdentifierOpenImageInNewWindow": "Open Image in New Tab",
            "WKMenuItemIdentifierOpenMediaInNewWindow": "Open Video in New Tab",
            "WKMenuItemIdentifierOpenFrameInNewWindow": "Open Frame in New Tab",
        ]
        for item in menu.items {
            guard let identifier = item.identifier?.rawValue else { continue }
            if let title = renamed[identifier] { item.title = title }
            if identifier == "WKMenuItemIdentifierSearchWeb" {
                item.title = "Search with \(SearchEngine.current.name)"
                item.target = self
                item.action = #selector(searchSelection)
            }
        }
    }

    @objc private func searchSelection() {
        Task {
            guard let text = try? await tab?.run("return String(getSelection())") as? String,
                  !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            tab?.browser?.open(SearchEngine.current.url(for: String(text.prefix(500))))
        }
    }
    #endif
}

/// Room beside and under the page that something docked there takes.
struct PageDock: Equatable {
    var leading: CGFloat = 0, trailing: CGFloat = 0, bottom: CGFloat = 0
}

#if os(macOS)
/// Puts a tab's page on screen. The page lives in the tab, not here, so it keeps going while
/// another tab is showing.
struct PageView: NSViewRepresentable {
    let webView: PageWebView
    /// Room under the page's end, so a site's footer scrolls clear of the bar. The page still
    /// runs beneath it, as under Safari's toolbar.
    var bottomSpace: CGFloat = 0

    func makeNSView(context: Context) -> Holder { Holder() }
    func updateNSView(_ holder: Holder, context: Context) {
        holder.show(webView)
        if webView.obscuredContentInsets.bottom != bottomSpace {
            webView.obscuredContentInsets = .init(top: 0, left: 0, bottom: bottomSpace, right: 0)
        }
    }

    final class Holder: NSView {
        func show(_ view: PageWebView) {
            guard view.superview !== self, !(subviews.contains { $0 === view }) else { return }
            subviews.forEach { $0.removeFromSuperview() }
            view.frame = bounds
            view.autoresizingMask = [.width, .height]
            addSubview(view)
            giveKeyboard()
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            giveKeyboard()
        }

        /// With nothing else using it, the keyboard is the page's: Space scrolls, and a field the
        /// site puts the cursor in can be typed into.
        private func giveKeyboard() {
            guard let window, window.firstResponder === window, let page = subviews.first else { return }
            window.makeFirstResponder(page)
        }
    }
}
#else
struct PageView: UIViewRepresentable {
    let webView: PageWebView
    var bottomSpace: CGFloat = 0

    func makeUIView(context: Context) -> Holder { Holder() }
    func updateUIView(_ holder: Holder, context: Context) {
        holder.show(webView)
        // On top of the safe area, which the page's scroll view already keeps clear.
        if webView.scrollView.contentInset.bottom != bottomSpace { webView.scrollView.contentInset.bottom = bottomSpace }
    }

    final class Holder: UIView {
        func show(_ view: PageWebView) {
            guard view.superview !== self else { return }
            subviews.forEach { $0.removeFromSuperview() }
            view.frame = bounds
            view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            addSubview(view)
        }
    }
}
#endif
