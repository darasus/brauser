import Foundation
import Testing
import WebKit
@testable import Brauser

@Suite(.serialized)
struct DeveloperTests {
    private func defaults() -> UserDefaults { UserDefaults(suiteName: "brauser-tests-\(UUID().uuidString)")! }

    @Test(arguments: ["http://localhost:3000", "https://localhost", "http://app.localhost:8080/x", "http://127.0.0.1:5173", "http://[::1]:3000/"])
    func marksThisComputer(address: String) {
        let mode = DevMode(defaults: defaults())
        #expect(!mode.marks(URL(string: address)))
        mode.isOn = true
        #expect(mode.marks(URL(string: address)))
    }

    @Test(arguments: ["https://example.com", "https://localhost.example.com", "https://notlocalhost", "http://192.168.1.4:3000", "file:///localhost"])
    func leavesEverythingElseAlone(address: String) {
        let mode = DevMode(defaults: defaults())
        mode.isOn = true
        #expect(!mode.marks(URL(string: address)))
    }

    @Test func offersOnceAndRemembers() {
        let defaults = defaults()
        let local = URL(string: "http://localhost:3000")
        let mode = DevMode(defaults: defaults)
        #expect(!mode.shouldOffer(for: URL(string: "https://example.com")))
        #expect(mode.shouldOffer(for: local))
        #expect(!mode.shouldOffer(for: local))
        mode.isOn = true
        #expect(DevMode(defaults: defaults).isOn)
    }

    @Test func findsTheTitle() {
        #expect(LocalServers.title(in: "<html><TITLE data-x>\n My  App &amp; more </TITLE>") == "My App & more")
        #expect(LocalServers.title(in: "{}") == "")
    }

    @Test func aClosedPortIsClosed() async {
        #expect(await !LocalServers.isOpen(59431))
    }

    @Test func showsJSONAsATree() async throws {
        let json = #"{"id":12345678901234567890,"tags":["a","b"],"site":"https://example.com/a","none":null,"deep":{"x":{"y":{"z":1}}}}"#
        let page = try await shown(json, type: "application/json")
        #expect(try await page("return document.body.dataset.brauserJson") == "tree")
        #expect(try await page("return document.querySelector('.number').textContent") == "12345678901234567890")
        #expect(try await page("return document.querySelector('a').href") == "https://example.com/a")
        #expect(try await page("return document.querySelector('pre').textContent") == json)
        #expect(try await page("document.querySelectorAll('.bar button')[1].click(); return String([...document.querySelectorAll('.key')].some(e => e.textContent === 'z'))") == "true")
    }

    @Test func leavesBrokenJSONAndPagesAlone() async throws {
        #expect(try await shown("{\"a\":", type: "application/json")("return String(document.body.dataset.brauserJson)") == "undefined")
        #expect(try await shown("<p>{}</p>", type: "text/html")("return String(document.body.dataset.brauserJson)") == "undefined")
    }

    @Test func pretendsToBeAPhone() async throws {
        let browser = BrowserModel()
        let tab = browser.active
        tab.load(URL(string: "data:text/html,hi")!)
        tab.setDevice(.phone)
        try await wait { !tab.isLoading && tab.webView?.url != nil }
        #expect((try await tab.run("return navigator.userAgent") as? String)?.contains("iPhone") == true)
        tab.setDevice(nil)
        try await wait { !tab.isLoading }
        #expect((try await tab.run("return navigator.userAgent") as? String)?.contains("Macintosh") == true)
    }

    /// Loads text as a given type, with the JSON script as Developer Mode adds it.
    private func shown(_ text: String, type: String) async throws -> (String) async throws -> String? {
        let configuration = WKWebViewConfiguration()
        configuration.userContentController.addUserScript(
            WKUserScript(source: PageSetup.resource("JSON"), injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: PageSetup.world))
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 600, height: 400), configuration: configuration)
        view.load(Data(text.utf8), mimeType: type, characterEncodingName: "utf-8", baseURL: URL(string: "https://example.com/")!)
        try await wait { !view.isLoading && view.url != nil }
        return { try await view.callAsyncJavaScript($0, arguments: [:], in: nil, contentWorld: PageSetup.world) as? String }
    }

    private func wait(_ done: () -> Bool) async throws {
        for _ in 0..<300 where !done() { try await Task.sleep(for: .milliseconds(10)) }
        #expect(done())
    }
}
