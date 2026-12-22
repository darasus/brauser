import Foundation
import Testing
import WebKit
@testable import Brauser

/// The whole way through WebKit: what pages ask for, windows they open, and pages that fail.
@Suite(.serialized)
struct PageTests {
    static func page(_ html: String, in browser: BrowserModel) async throws -> Tab {
        let tab = browser.active
        tab.makePage().loadHTMLString(html, baseURL: URL(string: "https://example.com")!)
        try await DownloadTests.wait { !tab.isLoading && tab.url != nil }
        return tab
    }

    @Test func dialogsWaitForAnAnswer() async throws {
        let tab = try await Self.page("<p>hi</p>", in: BrowserModel())
        let result = Task { try await tab.run("alert('one'); const yes = confirm('two'); const text = prompt('three', 'x'); return [yes, text].join()", in: .page) as? String }

        try await DownloadTests.wait { tab.questions.first?.kind == .alert("one") }
        #expect(tab.questions.first?.site == "example.com")
        tab.answer(try #require(tab.questions.first), .yes)
        try await DownloadTests.wait { tab.questions.first?.kind == .confirm("two") }
        tab.answer(try #require(tab.questions.first), .yes)
        try await DownloadTests.wait { tab.questions.first?.kind == .prompt("three", initial: "x") }
        tab.answer(try #require(tab.questions.first), .text("typed"))
        #expect(try await result.value == "true,typed")
        #expect(tab.questions.isEmpty)
    }

    @Test func closingATabAnswersItsQuestions() async throws {
        let browser = BrowserModel()
        let tab = try await Self.page("<script>setTimeout(() => confirm('leave?'), 10)</script>", in: browser)
        try await DownloadTests.wait { !tab.questions.isEmpty }
        // WebKit raises an exception when a question is dropped without an answer.
        browser.close(tab)
        #expect(tab.questions.isEmpty)
        #expect(browser.tabs.count == 1 && browser.active.isBlank)
    }

    @Test func aWindowAPageOpensCanTalkBack() async throws {
        let browser = BrowserModel()
        let opener = try await Self.page("<title>opener</title>", in: browser)
        _ = try await opener.run("window.w = window.open('about:blank', 'signin', 'width=400,height=400'); return 1", in: .page)
        #expect(browser.tabs.count == 2)
        let popup = browser.active
        #expect(popup.id != opener.id && !popup.isBlank)
        // What "Sign in with…" windows do: hand the answer to the page that opened them, then close.
        _ = try await popup.run("window.opener.answer = 'signed in'; window.close(); return 1", in: .page)
        try await DownloadTests.wait { browser.tabs.count == 1 }
        #expect(browser.active.id == opener.id)
        #expect(try await opener.run("return window.answer", in: .page) as? String == "signed in")
    }

    @Test func saysWhenNothingAnswers() async throws {
        let browser = BrowserModel()
        browser.active.load(try #require(URL(string: "http://localhost:59431/")))
        let tab = browser.active
        try await DownloadTests.wait { tab.problem != nil }
        #expect(tab.problem?.kind == .refused)
        #expect(tab.address?.absoluteString == "http://localhost:59431/")
        #expect(!tab.isBlank)
        #expect(tab.problem?.title == "Nothing is running here")
    }

    @Test func linksOpenedBehindLineUp() throws {
        let browser = BrowserModel()
        let start = browser.active
        func blank(_ name: String) throws -> URLRequest { URLRequest(url: try #require(URL(string: "about:blank#\(name)"))) }
        let a = browser.open(try blank("a"), inFront: false, from: start)
        let b = browser.open(try blank("b"), inFront: false, from: start)
        #expect(browser.tabs.map(\.id) == [start.id, a.id, b.id])
        #expect(browser.active.id == start.id)
        // Closing a tab goes back to the page that opened it.
        browser.select(b)
        browser.close(b)
        #expect(browser.active.id == start.id)
    }

    @Test func failuresNobodyShouldHearAbout() {
        func problem(_ domain: String, _ code: Int) -> PageProblem? {
            PageProblem(NSError(domain: domain, code: code), url: nil, replacedPage: false)
        }
        #expect(problem(NSURLErrorDomain, NSURLErrorCancelled) == nil)
        #expect(problem("WebKitErrorDomain", 102) == nil)
        #expect(problem(NSURLErrorDomain, NSURLErrorCannotFindHost)?.kind == .notFound)
        #expect(problem(NSURLErrorDomain, NSURLErrorServerCertificateUntrusted)?.kind == .certificate)
    }

    @Test func otherAppsLinksAreNotPages() throws {
        for own in ["https://a.b", "http://a", "about:blank", "blob:x", "data:text/html,x"] {
            #expect(PageDelegate.isPage(try #require(URL(string: own))))
        }
        for other in ["mailto:a@b.c", "zoommtg://x", "tel:123"] { #expect(!PageDelegate.isPage(try #require(URL(string: other)))) }
    }
}
