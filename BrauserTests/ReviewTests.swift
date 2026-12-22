import AppKit
import Foundation
import Testing
import WebKit
@testable import Brauser

/// Things that once went wrong.
@Suite(.serialized)
struct ReviewTests {
    /// An address that never answers (reserved for documentation), so a load to it stays under way.
    private let silent = "https://192.0.2.1/", otherSilent = "https://192.0.2.2/"

    @Test func aPageCantShowAnotherSitesAddress() async throws {
        let browser = BrowserModel()
        let tab = try await PageTests.page("<p>mine</p>", in: browser)
        _ = try await tab.run("location.href = '\(silent)'; return 1", in: .page)
        for _ in 0..<40 where tab.problem == nil {
            #expect(tab.host == "example.com")
            try await Task.sleep(for: .milliseconds(10))
        }
        tab.close()
    }

    @Test func anAskedForAddressShowsUntilThePageGoesElsewhere() async throws {
        let browser = BrowserModel()
        let tab = try await PageTests.page("<script>setTimeout(() => location.href = '\(otherSilent)', 250)</script>", in: browser)
        tab.load(URL(string: silent)!)
        #expect(tab.host == "192.0.2.1" && !tab.isSecure)
        try await DownloadTests.wait { tab.host == "example.com" || tab.problem != nil }
        tab.close()
    }

    @Test func aBlankWindowCantCallItselfASite() async throws {
        let browser = BrowserModel()
        let opener = try await PageTests.page("<p>hi</p>", in: browser)
        _ = try await opener.run("const w = window.open(''); w.document.title = 'accounts.google.com'; w.location.href = '\(silent)'; return 1", in: .page)
        let popup = browser.active
        #expect(popup.id != opener.id)
        for _ in 0..<20 where popup.problem == nil {
            #expect(["Blank Page", "Loading…"].contains(popup.place))
            try await Task.sleep(for: .milliseconds(10))
        }
        browser.closeEverything()
    }

    @Test func addressesChangedWithoutLoadingFollow() async throws {
        let tab = try await PageTests.page("<p>hi</p>", in: BrowserModel())
        let loads = tab.loads
        _ = try await tab.run("history.pushState({}, '', '/next'); return 1", in: .page)
        try await DownloadTests.wait { tab.url?.path() == "/next" }
        // The find bar stays open for these.
        #expect(tab.loads == loads)
    }

    @Test func linksShowWhereTheyReallyGo() {
        func target(_ text: String) -> String { Address.target(URL(string: text)!) }
        #expect(target("https://example.com/") == "example.com")
        #expect(target("https://bank.com:443@evil.org/x") == "evil.org/x")
        #expect(target("https://xn--pple-43d.com/a%E2%80%AEb") == "xn--pple-43d.com/a%E2%80%AEb")
        #expect(target("mailto:a@b.c") == "mailto:a@b.c")
    }

    @Test func passwordsOnlyGoToTheirOwnDocument() async throws {
        let tab = try await PageTests.page("<form><input name=user type=email><input type=password></form>", in: BrowserModel())
        #expect(try await tab.run("return window.__brauserPasswords.fill('me', 'secret', 'another')") as? Bool == false)
        #expect(try await tab.run("return document.querySelector('[type=password]').value") as? String == "")
    }

    @Test func aLinkToAFileLeavesNoTab() async throws {
        let folder = URL.temporaryDirectory.appending(path: "brauser-review-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: folder) }
        let browser = BrowserModel()
        let opener = try await PageTests.page("<p>hi</p>", in: browser)
        let before = Downloads.shared.items.count
        browser.open(URLRequest(url: URL(string: "data:application/x-brauser-test,hello")!), inFront: true, from: opener)
        try await DownloadTests.wait { browser.tabs.count == 1 }
        #expect(browser.active.id == opener.id)
        // The download goes on without its tab.
        try await DownloadTests.wait { Downloads.shared.items.count == before + 1 && Downloads.shared.items[0].state != .running }
        let item = try #require(Downloads.shared.items.first)
        #expect(item.state == .finished)
        if let file = item.file { try? FileManager.default.removeItem(at: file) }
        Downloads.shared.remove(item)
    }

    @Test func closingTheNewTabBarKeepsThePage() async throws {
        let model = AppModel()
        model.browser.active.load(URL(string: "data:text/html,page")!)
        let tab = model.browser.active
        model.newTab()
        model.perform(.closeTab)
        #expect(!model.bar.isOpen && model.browser.active.id == tab.id && !tab.isBlank)
    }

    @Test func anUnansweredQuestionIsNoRefusal() async throws {
        let tab = try await PageTests.page("<p>hi</p>", in: BrowserModel())
        let answer = Task { await tab.ask(.capture(camera: true, microphone: false), site: "example.com") }
        try await DownloadTests.wait { !tab.questions.isEmpty }
        tab.dismissQuestions()
        #expect(await answer.value == .dismissed)
    }

    @Test func aSleepingTabWakesWithItsZoom() {
        let saved = ["a", "b"].map { SavedTab(url: URL(string: "https://\($0).example.com/")!, title: $0) }
        let browser = BrowserModel(restoring: SavedWindow(tabs: saved, active: 0))
        browser.tabs[1].setZoom(1.25)
        browser.select(1)
        #expect(browser.active.webView?.pageZoom == 1.25)
        browser.closeEverything()
    }

    @Test func aMovedPrivateTabKeepsItsCookies() {
        let first = BrowserModel(isPrivate: true)
        first.active.makePage()
        first.open(URL(string: "about:blank#a")!)
        let tab = first.release(first.active)
        let second = BrowserModel(isPrivate: true, adopting: tab)
        #expect(second.store === first.store && !second.store.isPersistent)
        #expect(BrowserModel(isPrivate: true).store !== first.store)
    }

    @Test func aPinKeepsItsOwnIcon() {
        let pins = Pins(file: nil)
        let icon = URL(string: "https://a.example.com/icon.png")!
        let pin = Pin(url: URL(string: "https://a.example.com/")!, title: "a", icon: icon)
        pins.add(pin)
        pins.describe(pin.id, icon: URL(string: "https://other.org/icon.png")!, from: "other.org")
        #expect(pins.items[0].icon == icon)
        pins.describe(pin.id, icon: URL(string: "https://a.example.com/new.png")!, from: "a.example.com")
        #expect(pins.items[0].icon?.lastPathComponent == "new.png")
    }

    @Test func linksFromAPinnedTabLineUp() {
        let pins = Pins(file: nil)
        for name in ["one", "two"] { pins.add(Pin(url: URL(string: "https://\(name).example.com/")!, title: name)) }
        let browser = BrowserModel(pins: pins)
        let start = browser.tabs[0]
        let opened = ["a", "b", "c"].map { browser.open(URLRequest(url: URL(string: "about:blank#\($0)")!), inFront: false, from: start).id }
        #expect(Array(browser.tabs.map(\.id).dropFirst(2).prefix(3)) == opened)
        browser.closeEverything()
    }

    /// Types into the real field, in a window that isn't shown.
    @Test func deletingAfterTakingACompletionStays() async throws {
        History.shared.visit(URL(string: "https://zebrafish.example/")!, typed: true)
        let model = AppModel()
        model.bar.open()
        let field = AddressField.Field()
        let coordinator = AddressField.Coordinator(bar: model.bar)
        field.delegate = coordinator
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 300, height: 60), styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView?.addSubview(field)
        window.makeFirstResponder(field)
        let editor = try #require(field.currentEditor() as? NSTextView)
        editor.insertText("zeb", replacementRange: editor.selectedRange())
        #expect(field.stringValue == "zebrafish.example")
        editor.doCommand(by: #selector(NSResponder.moveRight(_:)))
        #expect(model.bar.typed == "zebrafish.example")
        editor.doCommand(by: #selector(NSResponder.deleteBackward(_:)))
        #expect(field.stringValue == "zebrafish.exampl")
        editor.insertText("e", replacementRange: editor.selectedRange())
        #expect(field.stringValue == "zebrafish.example")
        window.close()
    }
}
