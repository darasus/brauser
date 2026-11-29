import Foundation
import Observation
import WebKit

/// One tab: a WebKit page. Brauser shows only the active one, full screen.
@Observable
final class Tab: Identifiable {
    let id = UUID()
    let page: WebPage
    var labelsShown = false

    init() {
        page = WebPage(configuration: PageBridge.makeConfiguration())
    }

    var isBlank: Bool { page.url == nil || page.url?.absoluteString == "about:blank" }

    var displayTitle: String {
        if isBlank { return "New tab" }
        if !page.title.isEmpty { return page.title }
        return page.url?.host() ?? "Loading…"
    }

    var host: String {
        guard let host = page.url?.host() else { return "" }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }
}

@Observable
final class BrowserModel {
    private(set) var tabs: [Tab] = [Tab()]
    private(set) var activeIndex = 0

    var active: Tab { tabs[activeIndex] }

    func load(_ url: URL) {
        _ = active.page.load(URLRequest(url: url))
    }

    var canGoBack: Bool { !active.page.backForwardList.backList.isEmpty }
    var canGoForward: Bool { !active.page.backForwardList.forwardList.isEmpty }

    func back() -> Bool {
        guard let item = active.page.backForwardList.backList.last else { return false }
        _ = active.page.load(item)
        return true
    }

    func forward() -> Bool {
        guard let item = active.page.backForwardList.forwardList.first else { return false }
        _ = active.page.load(item)
        return true
    }

    func reload() { _ = active.page.reload() }
    func stop() { active.page.stopLoading() }

    /// Leaves the current site for the start page by opening a fresh tab in its place.
    func goHome() {
        tabs[activeIndex] = Tab()
    }

    @discardableResult
    func newTab(_ url: URL? = nil) -> Tab {
        let tab = Tab()
        tabs.insert(tab, at: activeIndex + 1)
        activeIndex += 1
        if let url { _ = tab.page.load(URLRequest(url: url)) }
        return tab
    }

    func closeActiveTab() {
        if tabs.count == 1 {
            tabs = [Tab()]
            activeIndex = 0
            return
        }
        tabs.remove(at: activeIndex)
        activeIndex = min(activeIndex, tabs.count - 1)
    }

    func select(_ index: Int) {
        guard tabs.indices.contains(index) else { return }
        activeIndex = index
    }

    func nextTab() { select((activeIndex + 1) % tabs.count) }
    func previousTab() { select((activeIndex - 1 + tabs.count) % tabs.count) }

    /// Finds a tab by spoken name: matches its host or title.
    func tabIndex(matching name: String) -> Int? {
        let query = URLResolver.cleanSpoken(name).replacingOccurrences(of: " ", with: "")
        guard !query.isEmpty else { return nil }
        return tabs.firstIndex { tab in
            let host = tab.host.lowercased().replacingOccurrences(of: " ", with: "")
            let title = tab.displayTitle.lowercased().replacingOccurrences(of: " ", with: "")
            return host.contains(query) || title.contains(query)
        }
    }
}
