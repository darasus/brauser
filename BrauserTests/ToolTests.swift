import Foundation
import Testing
import WebKit
@testable import Brauser

@Suite(.serialized)
struct FindTests {
    private func tab(_ html: String) async throws -> Tab {
        let browser = BrowserModel()
        let tab = browser.active
        tab.makePage().loadHTMLString("<body style='font:16px sans-serif'>\(html)</body>", baseURL: URL(string: "https://example.com/"))
        for _ in 0..<300 where tab.isLoading || tab.webView?.url == nil { try await Task.sleep(for: .milliseconds(10)) }
        retained.append(browser)
        return tab
    }
    private let retained = Kept()
    private final class Kept { var all: [BrowserModel] = []; func append(_ b: BrowserModel) { all.append(b) } }

    private func search(_ text: String, _ tab: Tab) async throws -> (count: Int, index: Int) {
        try await PageFind.call("search(text)", on: tab, text: text)
    }

    @Test func countsAndGoesRound() async throws {
        let tab = try await tab("<p>One bear, two Bears</p><p>and a BEAR</p>")
        #expect(try await search("bear", tab) == (3, 1))
        #expect(try await PageFind.call("step(1)", on: tab) == (3, 2))
        #expect(try await PageFind.call("step(-1)", on: tab) == (3, 1))
        #expect(try await PageFind.call("step(-1)", on: tab) == (3, 3))
        #expect(try await PageFind.call("clear()", on: tab) == (0, 0))
    }

    @Test func findsWordsAcrossElementsButNotAcrossParagraphs() async throws {
        let tab = try await tab("<p>brown <b>be</b>ar</p><p>polar</p><p>bear</p>")
        #expect(try await search("brown bear", tab).count == 1)
        #expect(try await search("polarbear", tab).count == 0)
        #expect(try await search("bear", tab).count == 2)
    }

    @Test func leavesOutWhatNobodySees() async throws {
        let tab = try await tab("<p style='display:none'>bear</p><script>var bear</script><p>bear</p>")
        #expect(try await search("bear", tab).count == 1)
    }

    @Test func takesSignsLiterally() async throws {
        let tab = try await tab("<p>a+b (c) $5.00 [x]</p>")
        #expect(try await search("$5.00 [", tab).count == 1)
        #expect(try await search("   ", tab).count == 0)
    }

    @Test func goesToAMatchFurtherDown() async throws {
        let tab = try await tab("<div style='height:4000px'></div><p>bear</p>")
        _ = try await search("bear", tab)
        let scrolled = try await tab.run("return scrollY") as? Double ?? 0
        #expect(scrolled > 1000)
    }

    @Test func remembersZoomPerSite() {
        let host = "zoom-\(UUID().uuidString).example"
        #expect(Zoom.level(for: host) == 1)
        Zoom.set(1.25, for: host)
        #expect(Zoom.level(for: host) == 1.25)
        Zoom.set(1, for: host)
        #expect(UserDefaults.standard.dictionary(forKey: "zoom")?[host] == nil)
        #expect(Zoom.step(from: 1, by: 1) == 1.1)
        #expect(Zoom.step(from: 1, by: -1) == 0.9)
        #expect(Zoom.step(from: 3, by: 1) == 3)
        #expect(Zoom.step(from: 0.5, by: -1) == 0.5)
    }

    @Test func opensAFile() async throws {
        let file = URL.temporaryDirectory.appending(path: "brauser-\(UUID().uuidString).html")
        try Data("<title>From a file</title>".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let browser = BrowserModel()
        browser.active.load(file)
        for _ in 0..<300 where browser.active.title != "From a file" { try await Task.sleep(for: .milliseconds(10)) }
        #expect(browser.active.title == "From a file")
        #expect(browser.saved.tabs.isEmpty)
    }

    @Test func makesAPDF() async throws {
        let tab = try await tab("<h1>Bears</h1>")
        let data = try #require(try await tab.webView?.pdf())
        #expect(data.starts(with: Data("%PDF".utf8)))
    }
}

struct BookmarkImportTests {
    @Test func readsChrome() throws {
        let json = #"""
        {"roots":{"bookmark_bar":{"name":"Bookmarks bar","type":"folder","children":[
          {"type":"url","name":"Bears","url":"https://bears.org/"},
          {"type":"folder","name":"Work","children":[{"type":"url","name":"","url":"https://www.example.com/a"},
            {"type":"folder","name":"Deep","children":[{"type":"url","name":"D","url":"https://deep.org"}]}]},
          {"type":"url","name":"Script","url":"javascript:alert(1)"}]},
          "other":{"type":"folder","children":[]}},"version":1}
        """#
        let found = try BookmarkImport.read(Data(json.utf8))
        #expect(found.map(\.title) == ["Bears", "example.com/a", "D"])
        #expect(found.map(\.folder) == ["", "Work", "Work / Deep"])
    }

    @Test func readsHTML() throws {
        let html = """
        <!DOCTYPE NETSCAPE-Bookmark-file-1><H1>Bookmarks</H1><DL><p>
        <DT><H3 ADD_DATE="1" PERSONAL_TOOLBAR_FOLDER="true">Bookmarks bar</H3><DL><p>
          <DT><A HREF="https://bears.org/?a=1&amp;b=2" ADD_DATE="1600000000">Brown &amp; black</A>
          <DT><H3>Work</H3><DL><p><DT><A HREF="https://work.org">Work</A></DL><p>
          <DT><A HREF="https://after.org">After</A>
        </DL><p></DL><p>
        """
        let found = try BookmarkImport.read(Data(html.utf8))
        #expect(found.map(\.title) == ["Brown & black", "Work", "After"])
        #expect(found.map(\.folder) == ["", "Work", ""])
        #expect(found[0].url.absoluteString == "https://bears.org/?a=1&b=2")
        #expect(found[0].added == Date(timeIntervalSince1970: 1_600_000_000))
    }

    @Test func readsSafari() throws {
        let file: [String: Any] = ["Children": [["Title": "BookmarksBar", "WebBookmarkType": "WebBookmarkTypeList", "Children": [
            ["WebBookmarkType": "WebBookmarkTypeLeaf", "URLString": "https://bears.org", "URIDictionary": ["title": "Bears"]],
        ]], ["Title": "com.apple.ReadingList", "Children": [
            ["WebBookmarkType": "WebBookmarkTypeLeaf", "URLString": "https://read.org", "URIDictionary": ["title": "Read"]],
        ]]]]
        let found = try BookmarkImport.read(PropertyListSerialization.data(fromPropertyList: file, format: .binary, options: 0))
        #expect(found.map(\.folder) == ["", "Reading List"])
    }

    @Test(arguments: ["", "hello", "{}", "<html></html>"])
    func saysWhenThereIsNothing(text: String) {
        #expect(throws: BookmarkImport.Problem.self) { try BookmarkImport.read(Data(text.utf8)) }
    }

    @Test func clearsFromTheRightMoment() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        #expect(ClearData.Range.hour.start(now: now) == now.addingTimeInterval(-3600))
        #expect(ClearData.Range.all.start(now: now) == .distantPast)
        #expect(ClearData.Range.today.start(now: now) <= now)
    }
}
