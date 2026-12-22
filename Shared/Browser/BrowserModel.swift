import Foundation
import Observation
import WebKit

/// The tabs of one window. Only the active one is on screen.
@Observable
final class BrowserModel {
    private(set) var tabs: [Tab] = []
    private(set) var activeIndex = 0

    /// Shows a short message in the bar.
    @ObservationIgnored var onStatus: (String) -> Void = { _ in }

    init() { tabs = [Tab(browser: self)] }

    var active: Tab { tabs[activeIndex] }

    func say(_ message: String) { onStatus(message) }

    // MARK: Opening

    /// An empty tab after the active one.
    @discardableResult
    func newTab() -> Tab {
        let tab = Tab(browser: self)
        insert(tab, inFront: true)
        return tab
    }

    @discardableResult
    func open(_ url: URL, inFront: Bool = true, typed: Bool = false) -> Tab {
        let tab = Tab(browser: self)
        insert(tab, inFront: inFront)
        tab.load(url, typed: typed)
        return tab
    }

    /// Opens a link in a tab of its own. Links opened one after another from the same page
    /// line up in the order they were clicked.
    @discardableResult
    func open(_ request: URLRequest, inFront: Bool, from opener: Tab? = nil) -> Tab {
        let tab = Tab(browser: self)
        tab.opener = opener
        insert(tab, inFront: inFront)
        tab.load(request)
        return tab
    }

    /// A window a page opened, as a tab beside it.
    func openPopup(from opener: Tab, configuration: WKWebViewConfiguration) -> Tab {
        let tab = Tab(browser: self)
        tab.opener = opener
        tab.makePage(configuration: configuration)
        insert(tab, inFront: true)
        return tab
    }

    private func insert(_ tab: Tab, inFront: Bool) {
        var index = activeIndex + 1
        if let opener = tab.opener, let start = tabs.firstIndex(where: { $0.id == opener.id }) {
            index = start + 1
            while !inFront, index < tabs.count, tabs[index].opener?.id == opener.id { index += 1 }
        }
        tabs.insert(tab, at: min(index, tabs.count))
        if inFront { activeIndex = min(index, tabs.count - 1) } else if index <= activeIndex { activeIndex += 1 }
    }

    // MARK: Closing

    func closeActiveTab() { close(active) }

    /// Closes a tab. The last one is replaced by a fresh start page.
    func close(_ tab: Tab) {
        guard let index = tabs.firstIndex(where: { $0.id == tab.id }) else { return }
        let wasActive = index == activeIndex
        let opener = tab.opener
        tabs.remove(at: index)
        if tabs.isEmpty { tabs = [Tab(browser: self)] }
        if index < activeIndex { activeIndex -= 1 }
        activeIndex = min(activeIndex, tabs.count - 1)
        // Back to the page that opened it, if that is still here.
        if wasActive, let opener, let back = tabs.firstIndex(where: { $0.id == opener.id }) { activeIndex = back }
        tab.close()
    }

    func closeAll(except tab: Tab) {
        guard tabs.contains(where: { $0.id == tab.id }) else { return }
        let others = tabs.filter { $0.id != tab.id }
        tabs = [tab]
        activeIndex = 0
        others.forEach { $0.close() }
    }

    // MARK: Switching

    func select(_ index: Int) {
        guard tabs.indices.contains(index) else { return }
        activeIndex = index
    }

    func select(_ tab: Tab) {
        if let index = tabs.firstIndex(where: { $0.id == tab.id }) { select(index) }
    }

    func nextTab() { select((activeIndex + 1) % tabs.count) }
    func previousTab() { select((activeIndex - 1 + tabs.count) % tabs.count) }
}
