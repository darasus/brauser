import Foundation
import Observation
import WebKit

/// The tabs of one window, pinned ones first. Only the active one is on screen.
@Observable
final class BrowserModel {
    let id = UUID()
    let isPrivate: Bool
    private(set) var tabs: [Tab] = []
    private(set) var activeIndex = 0

    /// Cookies and everything else sites keep. A private window has its own, gone when it closes.
    @ObservationIgnored let store: WKWebsiteDataStore
    @ObservationIgnored private let pins: Pins?
    /// Shows a short message in the bar.
    @ObservationIgnored var onStatus: (String) -> Void = { _ in }
    /// Something to remember for next time changed.
    @ObservationIgnored var onChange: () -> Void = {}
    /// A closed tab, and where it was.
    @ObservationIgnored var onClosed: (SavedTab, Int) -> Void = { _, _ in }

    init(isPrivate: Bool = false, pins: Pins? = nil, restoring saved: SavedWindow? = nil, adopting tab: Tab? = nil) {
        self.isPrivate = isPrivate
        self.pins = isPrivate ? nil : pins
        // A tab moved from another private window brings its cookies: they are one session.
        store = isPrivate ? tab?.webView?.configuration.websiteDataStore ?? .nonPersistent() : .default()
        tabs = (self.pins?.items ?? []).map { Tab(browser: self, pin: $0) }
        let pinned = tabs.count
        tabs += (saved?.tabs ?? []).map { Tab(browser: self, saved: $0) }
        if let tab {
            tab.browser = self
            tabs.append(tab)
        }
        if let pin = saved?.activePin, let index = tabs.firstIndex(where: { $0.pin == pin }) {
            activeIndex = index
        } else {
            if tabs.count == pinned { tabs.append(Tab(browser: self)) }
            activeIndex = min(pinned + max(saved?.active ?? 0, 0), tabs.count - 1)
        }
        self.pins?.add(window: self)
        active.wake()
    }

    var active: Tab { tabs[activeIndex] }
    var pinned: ArraySlice<Tab> { tabs.prefix { $0.pin != nil } }
    var regular: ArraySlice<Tab> { tabs.dropFirst(pinned.count) }
    /// Only a start page: closing that closes the window.
    var isEmpty: Bool { active.isBlank && regular.count == 1 }

    var saved: SavedWindow {
        let kept = regular.filter { !$0.isBlank }
        return SavedWindow(tabs: kept.compactMap(\.saved), active: kept.firstIndex { $0.id == active.id }, activePin: active.pin)
    }

    func say(_ message: String) { onStatus(message) }

    private func index(of tab: Tab) -> Int? { tabs.firstIndex { $0.id == tab.id } }

    /// After every change: the tab on screen has its page, and the change is kept.
    private func settle() {
        active.wake()
        active.lastShown = .now
        onChange()
    }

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

    /// Brings a closed tab back where it was.
    func reopen(_ saved: SavedTab, at index: Int) {
        let tab = Tab(browser: self, saved: saved)
        let place = min(max(index, pinned.count), tabs.count)
        // An empty tab in front has done its work.
        let blank = active.isBlank ? active : nil
        tabs.insert(tab, at: place)
        activeIndex = place
        if let blank { discard(blank) }
        settle()
    }

    private func insert(_ tab: Tab, inFront: Bool) {
        var index = activeIndex + 1
        if let opener = tab.opener, let start = self.index(of: opener) {
            index = max(start + 1, pinned.count)
            while !inFront, index < tabs.count, tabs[index].opener?.id == opener.id { index += 1 }
        }
        index = min(max(index, pinned.count), tabs.count)
        tabs.insert(tab, at: index)
        if inFront { activeIndex = index } else if index <= activeIndex { activeIndex += 1 }
        settle()
    }

    // MARK: Closing

    func closeActiveTab() { close(active) }

    /// Closes a tab. The last one is replaced by a fresh start page. A pinned one stays in the
    /// list and goes back to where it was pinned, without a page until it is opened again.
    func close(_ tab: Tab) {
        guard let index = index(of: tab) else { return }
        if let id = tab.pin, let pin = pins?.items.first(where: { $0.id == id }) {
            tab.sleep(as: SavedTab(url: pin.url, title: pin.title, icon: pin.icon))
            if index == activeIndex {
                if let last = regular.max(by: { $0.lastShown < $1.lastShown }) { select(last) } else { newTab() }
            }
            return onChange()
        }
        if let saved = tab.saved { onClosed(saved, index) }
        discard(tab)
        settle()
    }

    /// A link opened a tab and turned out to be a file: the tab has nothing to show.
    func closeIfOnlyADownload(_ tab: Tab?) {
        guard let tab, tab.opener != nil, tab.webView?.backForwardList.currentItem == nil else { return }
        Task {
            // The page that opened it can have written something there itself.
            let hasContent = try? await tab.run("return !!document.body && document.body.childNodes.length > 0") as? Bool
            guard hasContent != true, index(of: tab) != nil else { return }
            discard(tab)
            settle()
        }
    }

    /// Takes a tab out of the list and picks what to show instead.
    private func discard(_ tab: Tab) {
        guard let index = index(of: tab) else { return }
        remove(at: index)
        tab.close()
    }

    private func remove(at index: Int) {
        let wasActive = index == activeIndex
        let opener = tabs[index].opener
        tabs.remove(at: index)
        if regular.isEmpty, wasActive || tabs.isEmpty { tabs.append(Tab(browser: self)) }
        if index < activeIndex { activeIndex -= 1 }
        activeIndex = min(activeIndex, tabs.count - 1)
        // Back to the page that opened it, if that is still here.
        if wasActive, let opener, let back = self.index(of: opener) { activeIndex = back }
    }

    func closeAll(except tab: Tab) {
        guard index(of: tab) != nil else { return }
        select(tab)
        for (index, other) in tabs.enumerated().reversed() where other.id != tab.id && other.pin == nil {
            if let saved = other.saved { onClosed(saved, index) }
            discard(other)
        }
        settle()
    }

    /// Gives a tab away to another window, page and all.
    func release(_ tab: Tab) -> Tab? {
        guard let index = index(of: tab), tab.pin == nil, regular.count > 1 else { return nil }
        remove(at: index)
        tab.browser = nil
        settle()
        return tab
    }

    /// The window is closing.
    func closeEverything() {
        for tab in tabs { tab.close() }
    }

    // MARK: Pinning

    func pin(_ tab: Tab) {
        guard let pins, tab.pin == nil, let url = tab.address, !tab.isBlank else { return }
        let pin = Pin(url: url, title: tab.displayTitle, icon: tab.iconURL)
        tab.pin = pin.id
        // Tells every window, this one too, which then puts the tab in its place.
        pins.add(pin)
    }

    func unpin(_ tab: Tab) {
        guard let pins, let id = tab.pin else { return }
        tab.pin = nil
        if tab.isAsleep, tab.id != active.id { tab.wake() }
        pins.remove(id)
    }

    /// Makes the pinned tabs match the list all windows share.
    func followPins() {
        guard let pins else { return }
        let shown = active
        var known: [UUID: Tab] = [:]
        for tab in tabs { if let pin = tab.pin { known[pin] = tab } }
        var loose = tabs.filter { $0.pin == nil }
        let pinned = pins.items.map { item in known.removeValue(forKey: item.id) ?? Tab(browser: self, pin: item) }
        // Unpinned in another window: a page in use here stays as an ordinary tab.
        for tab in known.values {
            tab.pin = nil
            if tab.isAsleep, tab.id != shown.id { tab.close() } else { loose.insert(tab, at: 0) }
        }
        tabs = pinned + loose
        if tabs.isEmpty { tabs = [Tab(browser: self)] }
        activeIndex = index(of: shown) ?? tabs.count - 1
        settle()
    }

    // MARK: Moving

    /// Moves a tab within its own part of the list: pinned tabs stay among the pinned ones.
    func move(_ tab: Tab, to index: Int) {
        guard let from = self.index(of: tab) else { return }
        let count = pinned.count
        let range = tab.pin == nil ? count...(tabs.count - 1) : 0...(count - 1)
        let to = min(max(index, range.lowerBound), range.upperBound)
        guard to != from else { return }
        if let pin = tab.pin {
            pins?.move(pin, to: to)
        } else {
            let shown = active
            tabs.insert(tabs.remove(at: from), at: to)
            activeIndex = self.index(of: shown) ?? 0
            onChange()
        }
    }

    // MARK: Switching

    func select(_ index: Int) {
        guard tabs.indices.contains(index) else { return }
        activeIndex = index
        settle()
    }

    func select(_ tab: Tab) {
        if let index = index(of: tab) { select(index) }
    }

    func nextTab() { select((activeIndex + 1) % tabs.count) }
    func previousTab() { select((activeIndex - 1 + tabs.count) % tabs.count) }
}
