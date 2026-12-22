import Foundation
import SwiftUI
import WebKit

/// How a page is set up: Brauser's scripts, in their own content world, and WebKit's settings.
enum PageSetup {
    static let world = WKContentWorld.world(name: "brauser")

    static func resource(_ name: String) -> String {
        guard let url = Bundle.main.url(forResource: name, withExtension: "js"),
              let source = try? String(contentsOf: url, encoding: .utf8)
        else { fatalError("\(name).js missing from the app bundle") }
        return source
    }

    /// The password manager's field watcher, in Brauser's world so pages can't reach it.
    static let autofillScript = WKUserScript(source: resource("Autofill"), injectionTime: .atDocumentStart,
                                             forMainFrameOnly: true, in: world)
    /// Passkeys: in the page's world, where sites call WebAuthn.
    static let passkeyScript = WKUserScript(source: resource("Passkeys"), injectionTime: .atDocumentStart,
                                            forMainFrameOnly: true, in: .page)

    /// Tells Brauser which way the page is being scrolled, so the input can shrink out of the
    /// way while reading (as in Safari on iPhone). Follows the page and big scrolling panels,
    /// not small ones such as menus and carousels.
    static let scrollWatch = WKUserScript(
        source: """
        (() => {
          const handler = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.brauserPage;
          if (!handler || window.__brauserScroll) return;
          window.__brauserScroll = true;
          const last = new WeakMap();
          let state = 'top', travel = 0;
          const send = (next) => { if (next !== state) { state = next; handler.postMessage({ type: 'scroll', state: next }); } };
          document.addEventListener('scroll', (e) => {
            const root = document.scrollingElement || document.documentElement;
            const el = e.target === document ? root : e.target;
            if (!(el instanceof Element)) return;
            if (el !== root && el.clientHeight < innerHeight * 0.5) return;
            const y = el.scrollTop;
            // The page itself starts at the top; a panel's first scroll only sets where it was.
            const before = last.has(el) ? last.get(el) : (el === root ? 0 : y);
            last.set(el, y);
            if (y <= 8) { travel = 0; send('top'); return; }
            // The end of the page counts as reading on: the input stays small until you scroll back up.
            if (y + el.clientHeight >= el.scrollHeight - 4) { travel = 0; send('down'); return; }
            const step = y - before;
            if (step === 0) return;
            if (Math.sign(step) !== Math.sign(travel)) travel = 0;
            travel += step;
            if (travel > 30) send('down');
            else if (travel < -30) send('up');
          }, { capture: true, passive: true });
          // The colour at the bottom of what's showing, for the fade under the input.
          const solid = (el) => {
            if (!el) return null;
            const text = getComputedStyle(el).backgroundColor;
            const n = (text.match(/[\\d.]+/g) || []).map(Number);
            if (n.length < 3) return null;
            if (text.startsWith('rgb')) return (n.length > 3 ? n[3] : 1) < 0.5 ? null : n.slice(0, 3);
            if (text.startsWith('color(')) return (n.length > 3 ? n[3] : 1) < 0.5 ? null : n.slice(0, 3).map((v) => v * 255);
            return null;
          };
          let sent = '', queued = false;
          const sample = () => {
            queued = false;
            let rgb = null;
            for (const el of document.elementsFromPoint(innerWidth / 2, innerHeight - 24)) { rgb = solid(el); if (rgb) break; }
            rgb = rgb || solid(document.body) || solid(document.documentElement) || [255, 255, 255];
            const key = rgb.map(Math.round).join(',');
            if (key === sent) return;
            sent = key;
            handler.postMessage({ type: 'color', r: rgb[0] / 255, g: rgb[1] / 255, b: rgb[2] / 255 });
          };
          // The site's icon, for the list of tabs. A bitmap one if there is one.
          const icon = () => {
            const links = Array.from(document.querySelectorAll('link[rel~="icon"], link[rel="apple-touch-icon"]'));
            const bitmap = links.find((l) => l.href && !/svg/.test(l.type || '') && !/\\.svg(\\?|$)/.test(l.href));
            handler.postMessage({ type: 'icon', href: bitmap ? bitmap.href : location.origin + '/favicon.ico' });
          };
          document.addEventListener('DOMContentLoaded', icon);
          addEventListener('load', icon);
          const sampleSoon = () => { if (!queued) { queued = true; setTimeout(sample, 120); } };
          document.addEventListener('scroll', sampleSoon, { capture: true, passive: true });
          document.addEventListener('DOMContentLoaded', sampleSoon);
          addEventListener('load', () => { sampleSoon(); setTimeout(sampleSoon, 1500); });
          addEventListener('resize', sampleSoon);
          // Light and dark, and what a click shows on the page without loading another.
          matchMedia('(prefers-color-scheme: dark)').addEventListener('change', sampleSoon);
          addEventListener('click', () => setTimeout(sampleSoon, 300), true);
        })();
        """,
        injectionTime: .atDocumentStart,
        forMainFrameOnly: true,
        in: world
    )

    #if os(macOS)
    /// Which link the pointer is on. Only real pointer moves count, not ones a page makes up.
    private static let linkWatch = WKUserScript(
        source: """
        (() => {
          const handler = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.brauserPage;
          if (!handler || window.__brauserLinks) return;
          window.__brauserLinks = true;
          let sent = '';
          const send = (href) => { if (href !== sent) { sent = href; handler.postMessage({ type: 'link', href }); } };
          document.addEventListener('mouseover', (e) => {
            if (!e.isTrusted) return;
            const link = e.composedPath().find((el) => (el instanceof HTMLAnchorElement || el instanceof HTMLAreaElement) && el.href);
            send(link ? String(link.href).slice(0, 2000) : '');
          }, { capture: true, passive: true });
          document.documentElement.addEventListener('mouseleave', () => send(''));
          addEventListener('blur', () => send(''));
        })();
        """,
        injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: world)
    #endif

    /// Every page's scripts and the ears for their messages. One for all of them: a message
    /// says which page it came from, and windows that sites open get these without extra work.
    static let content: WKUserContentController = {
        let content = WKUserContentController()
        content.add(PageEvents(), contentWorld: world, name: "brauserPage")
        content.add(PasswordMessages(), contentWorld: world, name: "brauserPasswords")
        content.addScriptMessageHandler(PasskeyMessages(), contentWorld: .page, name: "brauserPasskeys")
        return content
    }()

    private static let jsonScript = WKUserScript(source: resource("JSON"), injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: world)

    /// Gives pages opened from now on the scripts that go with the settings.
    static func loadScripts() {
        content.removeAllUserScripts()
        for script in [autofillScript, passkeyScript, scrollWatch] { content.addUserScript(script) }
        #if os(macOS)
        content.addUserScript(linkWatch)
        if DevMode.shared.isOn { content.addUserScript(jsonScript) }
        #endif
        hasScripts = true
    }

    private static var hasScripts = false

    static func configuration(store: WKWebsiteDataStore = .default()) -> WKWebViewConfiguration {
        if !hasScripts { loadScripts() }
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = store
        configuration.userContentController = content
        // Identify as Safari so sites serve their normal pages.
        configuration.applicationNameForUserAgent = "Version/26.0 Safari/605.1.15"
        configuration.preferences.isElementFullscreenEnabled = true
        // No windows a click didn't ask for.
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        // Sound waits for a click, as in Safari; silent video may play.
        configuration.mediaTypesRequiringUserActionForPlayback = .audio
        #if os(iOS)
        configuration.allowsInlineMediaPlayback = true
        #endif
        return configuration
    }
}

/// A colour read from the page.
struct PageColor: Equatable, Sendable {
    var red: Double, green: Double, blue: Double

    var isDark: Bool { 0.299 * red + 0.587 * green + 0.114 * blue < 0.43 }
}

#if os(iOS)
extension PageColor {
    /// Nil for a see-through colour: there is no telling what is behind it.
    init?(_ color: UIColor?) {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        guard let color, color.getRed(&red, green: &green, blue: &blue, alpha: &alpha), alpha > 0.95 else { return nil }
        self.init(red: red, green: green, blue: blue)
    }
}
#endif

/// Messages about the page itself: which way it's scrolling and its colour at the bottom.
final class PageEvents: NSObject, WKScriptMessageHandler {
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.frameInfo.isMainFrame, let body = message.body as? [String: Any],
              let tab = (message.webView as? PageWebView)?.tab else { return }
        switch body["type"] as? String {
        case "scroll":
            let down = body["state"] as? String == "down"
            // One animation for everything that follows the scroll: the capsule and the fade.
            if tab.isScrolledDown != down { withAnimation(.promptReshape) { tab.isScrolledDown = down } }
        case "icon":
            let url = (body["href"] as? String).flatMap(URL.init(string:))
            if let url, url.scheme == "https" || url.scheme == "http", tab.iconURL != url { tab.iconURL = url }
        case "link":
            let link = (body["href"] as? String).flatMap(URL.init(string:)).map(Address.target)
            if tab.link != link { tab.link = link }
        case "color":
            func part(_ key: String) -> Double { min(max((body[key] as? NSNumber)?.doubleValue ?? 1, 0), 1) }
            let color = PageColor(red: part("r"), green: part("g"), blue: part("b"))
            if tab.bottomColor != color { tab.bottomColor = color }
        default:
            break
        }
    }
}
