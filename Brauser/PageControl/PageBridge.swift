import AppKit
import Foundation
import SwiftUI
import WebKit

/// An element on the page the agent can act on.
struct PageElement: Equatable, Sendable {
    var id: Int
    var label: String
    var role: String
    var score: Double = 0

    init?(_ any: Any?) {
        guard let dict = any as? [String: Any], let id = (dict["id"] as? NSNumber)?.intValue else { return nil }
        self.id = id
        label = dict["label"] as? String ?? ""
        role = dict["role"] as? String ?? ""
        score = (dict["score"] as? NSNumber)?.doubleValue ?? 0
    }
}

/// Calls into `PageAgent.js`, which runs in Brauser's own content world.
final class PageBridge {
    static let world = WKContentWorld.world(name: "brauser")

    static let agentSource = resource("PageAgent")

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

    /// Keeps links that open new windows in the same view, since Brauser shows one page at a time.
    static let sameWindowLinks = WKUserScript(
        source: """
        document.addEventListener('click', (e) => {
          const a = e.target.closest && e.target.closest('a[target]');
          if (a && a.target !== '_self') a.target = '_self';
        }, true);
        """,
        injectionTime: .atDocumentStart,
        forMainFrameOnly: false,
        in: world
    )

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
        })();
        """,
        injectionTime: .atDocumentStart,
        forMainFrameOnly: true,
        in: world
    )

    static func makeConfiguration(autofill: PageAutofill, events: PageEvents) -> WebPage.Configuration {
        var configuration = WebPage.Configuration()
        let content = configuration.userContentController
        content.addUserScript(sameWindowLinks)
        content.addUserScript(autofillScript)
        content.addUserScript(passkeyScript)
        content.addUserScript(scrollWatch)
        content.add(events, contentWorld: world, name: "brauserPage")
        content.add(PasswordMessages(autofill), contentWorld: world, name: "brauserPasswords")
        content.addScriptMessageHandler(PasskeyMessages(autofill), contentWorld: .page, name: "brauserPasskeys")
        // Identify as Safari so sites serve their normal pages.
        configuration.applicationNameForUserAgent = "Version/26.0 Safari/605.1.15"
        return configuration
    }

    @discardableResult
    func call(_ page: WebPage, _ expression: String, _ arguments: [String: Any] = [:]) async -> Any? {
        do {
            return try await page.callJavaScript(
                Self.agentSource + "\nreturn window.__brauser." + expression + ";",
                arguments: arguments,
                contentWorld: Self.world
            )
        } catch {
            return nil
        }
    }

    func match(_ query: String, fieldsOnly: Bool = false, on page: WebPage) async -> PageElement? {
        PageElement(await call(page, "match(query, fieldsOnly)", ["query": query, "fieldsOnly": fieldsOnly]))
    }

    func elements(on page: WebPage, limit: Int = 60, fieldsOnly: Bool = false) async -> [PageElement] {
        let list = await call(page, "elements(limit, fieldsOnly)", ["limit": limit, "fieldsOnly": fieldsOnly]) as? [Any] ?? []
        return list.compactMap(PageElement.init)
    }

    func defaultField(on page: WebPage) async -> PageElement? {
        PageElement(await call(page, "defaultField()"))
    }

    func describe(_ id: Int, on page: WebPage) async -> PageElement? {
        PageElement(await call(page, "describe(id)", ["id": id]))
    }

    func labelInfo(_ number: Int, on page: WebPage) async -> PageElement? {
        PageElement(await call(page, "labelInfo(n)", ["n": number]))
    }

    func click(_ id: Int, on page: WebPage) async -> Bool {
        await call(page, "click(id)", ["id": id]) as? Bool ?? false
    }

    func fill(_ id: Int, text: String, on page: WebPage) async -> Bool {
        await call(page, "fill(id, text)", ["id": id, "text": text]) as? Bool ?? false
    }

    func submit(_ id: Int?, on page: WebPage) async -> Bool {
        await call(page, "submit(id)", ["id": id ?? 0]) as? Bool ?? false
    }

    func scroll(by fraction: Double, on page: WebPage) async {
        await call(page, "scroll(f)", ["f": fraction])
    }

    func scrollToEdge(bottom: Bool, on page: WebPage) async {
        await call(page, "scrollEdge(b)", ["b": bottom])
    }

    func find(_ text: String, on page: WebPage) async -> Bool {
        await call(page, "find(t)", ["t": text]) as? Bool ?? false
    }

    func showLabels(on page: WebPage) async -> Int {
        (await call(page, "showLabels()") as? NSNumber)?.intValue ?? 0
    }

    func hideLabels(on page: WebPage) async {
        await call(page, "hideLabels()")
    }

    func zoom(_ delta: Double, on page: WebPage) async -> Double {
        (await call(page, "zoom(d)", ["d": delta]) as? NSNumber)?.doubleValue ?? 1
    }

    func playPause(on page: WebPage) async -> String {
        await call(page, "playPause()") as? String ?? "none"
    }

    func isSearchField(_ id: Int?, on page: WebPage) async -> Bool {
        await call(page, "searchy(id)", ["id": id ?? 0]) as? Bool ?? false
    }

    /// The visible part of the page as a JPEG, at most `width` points wide.
    func screenshot(of page: WebPage, width: CGFloat = 1280) async -> Data? {
        guard let box = await call(page, "viewport()") as? [String: Any],
              let x = (box["x"] as? NSNumber)?.doubleValue, let y = (box["y"] as? NSNumber)?.doubleValue,
              let w = (box["w"] as? NSNumber)?.doubleValue, let h = (box["h"] as? NSNumber)?.doubleValue, w > 0, h > 0
        else { return nil }
        let rect = CGRect(x: x, y: y, width: w, height: h)
        guard let data = try? await page.exported(as: .image(region: .rect(rect), snapshotWidth: min(width, w))),
              let bitmap = NSBitmapImageRep(data: data)
        else { return nil }
        return bitmap.representation(using: .jpeg, properties: [.compressionFactor: 0.7])
    }

    func text(on page: WebPage, max: Int = 8000) async -> String {
        await call(page, "text(m)", ["m": max]) as? String ?? ""
    }
}

/// A colour read from the page.
struct PageColor: Equatable, Sendable {
    var red: Double, green: Double, blue: Double

    var isDark: Bool { 0.299 * red + 0.587 * green + 0.114 * blue < 0.43 }
}

/// Messages about the page itself: which way it's scrolling and its colour at the bottom.
final class PageEvents: NSObject, WKScriptMessageHandler {
    weak var tab: Tab?

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.frameInfo.isMainFrame, let body = message.body as? [String: Any], let tab else { return }
        switch body["type"] as? String {
        case "scroll":
            let down = body["state"] as? String == "down"
            // One animation for everything that follows the scroll: the capsule and the fade.
            if tab.isScrolledDown != down { withAnimation(.promptReshape) { tab.isScrolledDown = down } }
        case "icon":
            let url = (body["href"] as? String).flatMap(URL.init(string:))
            if let url, url.scheme == "https" || url.scheme == "http", tab.iconURL != url { tab.iconURL = url }
        case "color":
            func part(_ key: String) -> Double { min(max((body[key] as? NSNumber)?.doubleValue ?? 1, 0), 1) }
            let color = PageColor(red: part("r"), green: part("g"), blue: part("b"))
            if tab.bottomColor != color { tab.bottomColor = color }
        default:
            break
        }
    }
}
