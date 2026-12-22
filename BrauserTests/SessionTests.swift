import Foundation
import Testing
import WebKit
@testable import Brauser

@Suite(.serialized)
struct SessionTests {
    private func url(_ name: String) -> URL { URL(string: "https://\(name).example.com/")! }
    private func saved(_ names: String..., active: Int? = nil) -> SavedWindow {
        SavedWindow(tabs: names.map { SavedTab(url: url($0), title: $0) }, active: active)
    }
    private func titles(_ browser: BrowserModel) -> [String] { browser.tabs.map(\.displayTitle) }

    @Test func restoresTabsWithoutLoadingThem() {
        let browser = BrowserModel(restoring: saved("a", "b", "c", active: 1))
        #expect(titles(browser) == ["a", "b", "c"])
        #expect(browser.active.title == "b")
        #expect(!browser.active.isAsleep)
        #expect(browser.tabs[0].isAsleep && browser.tabs[2].isAsleep)
        browser.select(2)
        #expect(!browser.tabs[2].isAsleep)
    }

    @Test func savesWhatItRestored() {
        let window = saved("a", "b", "c", active: 1)
        let again = BrowserModel(restoring: window).saved
        #expect(again.tabs.map(\.url) == window.tabs.map(\.url))
        #expect(again.active == 1)
    }

    @Test func anEmptyWindowSavesNothing() {
        let browser = BrowserModel()
        #expect(browser.saved.tabs.isEmpty)
        #expect(browser.isEmpty)
    }

    @Test func comesBackWithTheWayBack() async throws {
        let first = BrowserModel()
        first.active.load(URL(string: "data:text/html,<title>One</title>")!)
        try await wait { first.active.title == "One" && !first.active.isLoading }
        first.active.load(URL(string: "data:text/html,<title>Two</title>")!)
        try await wait { first.active.title == "Two" && !first.active.isLoading }
        let state = try #require(first.active.webView?.interactionState as? Data)
        let tab = SavedTab(url: URL(string: "data:text/html,<title>Two</title>")!, title: "Two", state: state)
        let second = BrowserModel(restoring: SavedWindow(tabs: [tab], active: 0))
        try await wait { second.active.canGoBack }
        second.active.goBack()
        try await wait { second.active.title == "One" }
    }

    @Test func reopensAClosedTabInItsPlace() {
        let browser = BrowserModel(restoring: saved("a", "b", "c", active: 0))
        var closed: (SavedTab, Int)?
        browser.onClosed = { closed = ($0, $1) }
        browser.close(browser.tabs[1])
        #expect(titles(browser) == ["a", "c"])
        browser.reopen(closed!.0, at: closed!.1)
        #expect(titles(browser) == ["a", "b", "c"])
        #expect(browser.active.title == "b")
    }

    @Test func movesTabsAndKeepsTheOneOnScreen() {
        let browser = BrowserModel(restoring: saved("a", "b", "c", active: 0))
        browser.move(browser.tabs[0], to: 2)
        #expect(titles(browser) == ["b", "c", "a"])
        #expect(browser.active.title == "a")
        browser.move(browser.tabs[0], to: 99)
        #expect(titles(browser) == ["c", "a", "b"])
        #expect(browser.active.title == "a")
    }

    // MARK: Pinned tabs

    @Test func pinnedTabsAreTheSameInEveryWindow() {
        let pins = Pins(file: nil)
        let one = BrowserModel(pins: pins, restoring: saved("a", "b", active: 1))
        let two = BrowserModel(pins: pins)
        one.pin(one.tabs[1])
        #expect(titles(one) == ["b", "a"])
        #expect(one.active.title == "b")
        #expect(two.pinned.map(\.title) == ["b"])
        #expect(two.pinned.first?.isAsleep == true)
        #expect(two.active.isBlank)
        one.unpin(one.tabs[0])
        #expect(two.pinned.isEmpty)
        #expect(titles(two) == ["New Tab"])
        #expect(titles(one) == ["b", "a"])
    }

    @Test func closingAPinnedTabKeepsItInTheList() {
        let pins = Pins(file: nil)
        let browser = BrowserModel(pins: pins, restoring: saved("a", "b", active: 0))
        browser.pin(browser.active)
        browser.closeActiveTab()
        #expect(browser.pinned.map(\.title) == ["a"])
        #expect(browser.pinned.first?.isAsleep == true)
        #expect(browser.active.title == "b")
    }

    @Test func aWindowWithOnlyPinnedTabsGetsAStartPage() {
        let pins = Pins(file: nil)
        let browser = BrowserModel(pins: pins, restoring: saved("a", active: 0))
        browser.pin(browser.active)
        browser.closeActiveTab()
        #expect(browser.tabs.count == 2)
        #expect(browser.active.isBlank)
        #expect(browser.isEmpty)
    }

    @Test func pinnedTabsStayInFront() {
        let pins = Pins(file: nil)
        pins.add(Pin(url: url("p"), title: "p"))
        pins.add(Pin(url: url("q"), title: "q"))
        let browser = BrowserModel(pins: pins, restoring: saved("a", "b", active: 0))
        browser.move(browser.tabs[3], to: 0)
        #expect(titles(browser) == ["p", "q", "b", "a"])
        browser.move(browser.tabs[0], to: 3)
        #expect(titles(browser) == ["q", "p", "b", "a"])
        #expect(pins.items.map(\.title) == ["q", "p"])
        browser.select(0)
        browser.open(url("new"))
        #expect(browser.tabs[2].url == url("new"))
    }

    // MARK: Windows

    @Test func handsATabOverWithItsPage() {
        let browser = BrowserModel(restoring: saved("a", "b", active: 0))
        let page = browser.active.webView
        let tab = browser.release(browser.active)
        #expect(titles(browser) == ["b"])
        let other = BrowserModel(adopting: tab)
        #expect(other.tabs.count == 1)
        #expect(other.active.webView === page)
        #expect(page != nil)
        #expect(browser.release(browser.active) == nil)
    }

    @Test func privateWindowsKeepNothing() {
        let window = AppModel(isPrivate: true)
        #expect(!window.browser.store.isPersistent)
        window.browser.active.load(URL(string: "about:blank")!)
        #expect(window.browser.active.webView?.configuration.websiteDataStore === window.browser.store)
        #expect(!window.canPerform(.reopenTab))
        #expect(!window.canPerform(.pinTab))
    }

    @Test func writesAndReadsTheSession() throws {
        let file = URL.temporaryDirectory.appending(path: "brauser-\(UUID().uuidString)/session.json")
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let session = Session(file: file)
        let window = AppModel(restoring: saved("a", "b", active: 1))
        session.opened(window)
        session.saveNow()
        #expect(!FileManager.default.fileExists(atPath: file.path()), "nothing is written before the last session was read")
        #expect(session.restore().isEmpty)
        session.opened(AppModel(isPrivate: true))
        session.saveNow()
        let again = Session(file: file).restore()
        #expect(again.count == 1)
        #expect(again.first?.tabs.map(\.title) == ["a", "b"])
        #expect(again.first?.active == 1)
    }

    private func wait(_ done: () -> Bool) async throws {
        for _ in 0..<300 where !done() { try await Task.sleep(for: .milliseconds(10)) }
        #expect(done())
    }
}
