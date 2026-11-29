import Foundation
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

    static let agentSource: String = {
        guard let url = Bundle.main.url(forResource: "PageAgent", withExtension: "js"),
              let source = try? String(contentsOf: url, encoding: .utf8)
        else { fatalError("PageAgent.js missing from the app bundle") }
        return source
    }()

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

    static func makeConfiguration() -> WebPage.Configuration {
        var configuration = WebPage.Configuration()
        configuration.userContentController.addUserScript(sameWindowLinks)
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

    func text(on page: WebPage, max: Int = 8000) async -> String {
        await call(page, "text(m)", ["m": max]) as? String ?? ""
    }
}
