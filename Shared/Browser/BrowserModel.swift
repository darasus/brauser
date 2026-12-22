import Foundation
import SwiftUI
import Observation
import WebKit

/// One tab: a WebKit page. Brauser shows only the active one, full screen.
@Observable
final class Tab: Identifiable {
    let id = UUID()
    let page: WebPage
    var labelsShown = false
    /// The password manager's state for this tab.
    let autofill = PageAutofill()
    /// Scrolled down to read: the input shrinks out of the way.
    var isScrolledDown = false
    /// The site's icon, for the list of tabs.
    var iconURL: URL?
    /// The page's colour at the bottom of what's showing (the fade under the input takes it).
    var bottomColor: PageColor?
    @ObservationIgnored private let events = PageEvents()
    @ObservationIgnored private let navigation = PageNavigation()
    @ObservationIgnored private let downloads: Downloads
    /// WebKit holds its delegate weakly, so the tab keeps this one.
    @ObservationIgnored private var catcher: DownloadCatcher?

    init(downloads: Downloads = .shared) {
        self.downloads = downloads
        page = WebPage(configuration: PageBridge.makeConfiguration(autofill: autofill, events: events),
                       navigationDecider: navigation)
        autofill.tab = self
        events.tab = self
        navigation.tab = self
    }

    /// The web view inside `page`, once it exists.
    ///
    /// `WebPage` has no public way to it, so this reads the stored property by reflection. If a
    /// WebKit update renames it, pages end under the input again and downloads stop working
    /// (`DownloadTests` notices); nothing else breaks.
    var webView: WKWebView? {
        Mirror(reflecting: page).descendant("$__lazy_storage_$_backingWebView") as? WKWebView
    }

    /// Puts Brauser in line for this tab's downloads (see `DownloadCatcher`).
    func catchDownloads() {
        guard catcher == nil, let webView, let original = webView.navigationDelegate as? NSObject else { return }
        let catcher = DownloadCatcher(original: original, downloads: downloads)
        self.catcher = catcher
        webView.navigationDelegate = catcher
    }

    /// Leaves room under the page for the input: the page still runs beneath it, but its end
    /// (a site's footer) scrolls clear of it, as under Safari's toolbar.
    func reserveBottomSpace(_ height: CGFloat) async {
        for _ in 0..<30 {
            if let view = webView {
                if view.obscuredContentInsets.bottom != height {
                    view.obscuredContentInsets = .init(top: 0, left: 0, bottom: height, right: 0)
                }
                return
            }
            try? await Task.sleep(for: .milliseconds(100))
        }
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

    func closeActiveTab() { close(active) }

    /// Closes a tab. The last one is replaced by a fresh start page.
    func close(_ tab: Tab) {
        guard let index = tabs.firstIndex(where: { $0.id == tab.id }) else { return }
        if tabs.count == 1 {
            tabs = [Tab()]
            activeIndex = 0
            return
        }
        tabs.remove(at: index)
        if index < activeIndex {
            activeIndex -= 1
        } else {
            activeIndex = min(activeIndex, tabs.count - 1)
        }
    }

    func closeAll(except tab: Tab) {
        guard tabs.contains(where: { $0.id == tab.id }) else { return }
        tabs = [tab]
        activeIndex = 0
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
