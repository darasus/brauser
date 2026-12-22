import Foundation
import Testing
@testable import Brauser

struct SuggestionTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func page(_ address: String, _ title: String = "", visits: Int = 1, typed: Int = 0, daysAgo: Double = 0) -> History.Page {
        History.Page(id: Int64(address.hashValue), url: URL(string: address)!, title: title, visits: visits, typed: typed,
                     last: now.addingTimeInterval(-daysAgo * 86_400))
    }

    private func make(_ text: String, _ sources: Suggestions.Sources = .init(), completes: Bool = true) -> Suggestions.Result {
        Suggestions.make(for: text, from: sources, engine: .google, completes: completes, now: now)
    }

    @Test func nothingTypedMeansNothingToSuggest() {
        #expect(make("  ").rows.isEmpty)
    }

    @Test func wordsAreASearchFirst() {
        let result = make("brown bears")
        #expect(result.rows.first?.target == .search("brown bears"))
        #expect(result.completion == nil)
    }

    @Test func anAddressOpensFirstAndCanStillBeSearched() {
        let result = make("example.com")
        #expect(result.rows.first?.target == .page(URL(string: "https://example.com")!))
        #expect(result.rows.dropFirst().first?.target == .search("example.com"))
    }

    @Test func localhostOpensWithoutASecureConnection() {
        #expect(make("localhost:3000").rows.first?.target == .page(URL(string: "http://localhost:3000")!))
    }

    @Test func fillsInTheSiteVisitedMost() {
        let sources = Suggestions.Sources(history: [
            page("https://github.com/darasus/brauser", "Brauser", visits: 9),
            page("https://gitlab.com/", "GitLab", visits: 2),
        ])
        let result = make("gi", sources)
        #expect(result.completion == "github.com")
        #expect(result.rows.first?.target == .page(URL(string: "https://github.com/")!))
    }

    @Test func keepsTheLettersAsTyped() {
        let sources = Suggestions.Sources(history: [page("https://github.com/", visits: 9)])
        #expect(make("GiT", sources).completion == "GiThub.com")
    }

    @Test func fillsInPagesOnceASlashIsTyped() {
        let sources = Suggestions.Sources(history: [page("https://github.com/darasus/brauser", "Brauser", visits: 9)])
        #expect(make("github.com/d", sources).completion == "github.com/darasus/brauser")
    }

    @Test func doesNotFillInAfterDeleting() {
        let sources = Suggestions.Sources(history: [page("https://github.com/", visits: 9)])
        let result = make("gith", sources, completes: false)
        #expect(result.completion == nil)
        #expect(result.rows.first?.target == .search("gith"))
    }

    @Test func oldHabitsFade() {
        let sources = Suggestions.Sources(history: [
            page("https://newspaper.com/", visits: 30, daysAgo: 120),
            page("https://newsletter.com/", visits: 4),
        ])
        #expect(make("news", sources).completion == "newsletter.com")
    }

    @Test func offersOpenTabsInsteadOfASecondCopy() {
        let id = UUID()
        let sources = Suggestions.Sources(tabs: [.init(id: id, title: "Brown bears", url: URL(string: "https://bears.org/brown")!)])
        #expect(make("bears", sources).rows.contains { $0.target == .tab(id) })
    }

    @Test func findsActionsByName() {
        let sources = Suggestions.Sources(actions: BrowserAction.allCases)
        #expect(make("downl", sources).rows.contains { $0.target == .action(.downloads) })
        #expect(!make("do", sources).rows.contains { $0.source == .action })
    }

    @Test func showsAPageOnce() {
        let sources = Suggestions.Sources(
            bookmarks: [Bookmark(title: "Bears", url: URL(string: "https://bears.org/")!)],
            history: [page("https://bears.org/", "Bears", visits: 3), page("http://www.bears.org/", "Bears", visits: 1)])
        let pages = make("bears", sources).rows.filter { if case .page = $0.target { true } else { false } }
        #expect(pages.count == 1)
    }

    @Test func leavesRoomForTheSearchEngine() {
        let sources = Suggestions.Sources(history: (0..<20).map { page("https://site\($0).com/bears", "Bears \($0)", visits: 5) },
                                          searches: ["bears team", "bears near me", "bears score"])
        let rows = make("bears", sources).rows
        #expect(rows.count == Suggestions.limit)
        #expect(rows.count { $0.source == .search } == 3)
    }

    @Test func staysFastWithAFullHistory() {
        let sources = Suggestions.Sources(history: (0..<20_000).map { page("https://site\($0).example.com/path/\($0)", "A page about number \($0)", visits: $0 % 7) })
        let took = ContinuousClock().measure { _ = make("number", sources) }
        #expect(took < .milliseconds(1500)) // a debug build; released it is many times faster
        print("suggestions over 20,000 pages: \(took)")
    }

    // MARK: The search engine

    @Test(arguments: ["localhost:3000", "example.com", "https://a.b/c", "me@example.com", "x", "192.168.1.1"])
    func neverSendsAddresses(text: String) {
        #expect(!SearchSuggestions.isSearch(text))
    }

    @Test func readsWhatEnginesAnswer() {
        let answer = Data(#"["bear",["bear","bears","bear grylls"],[],{"x":1}]"#.utf8)
        #expect(SearchSuggestions.read(answer, for: "Bear") == ["bears", "bear grylls"])
        #expect(SearchSuggestions.read(Data("<html>".utf8), for: "bear").isEmpty)
    }

    @Test(arguments: SearchEngine.allCases)
    func escapesWhatIsTyped(engine: SearchEngine) {
        #expect(engine.suggestionsURL(for: "a&b=c d")?.absoluteString.hasSuffix("=a%26b%3Dc%20d") == true)
    }
}

struct LibraryTests {
    private let bears = URL(string: "https://bears.org/brown")!
    private func folder() -> URL { .temporaryDirectory.appending(path: "brauser-\(UUID().uuidString)", directoryHint: .isDirectory) }

    @Test func countsVisitsAndKeepsThem() {
        let folder = folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "history.sqlite")
        let first = History(file: file)
        first.visit(bears, typed: true)
        first.visit(bears)
        first.describe(bears, title: "Brown bears", icon: URL(string: "https://bears.org/icon.png"))
        let again = History(file: file)
        let page = again.pages[bears.absoluteString]
        #expect(page?.visits == 2)
        #expect(page?.typed == 1)
        #expect(page?.title == "Brown bears")
        #expect(page?.icon?.lastPathComponent == "icon.png")
        #expect(again.visits().count == 2)
    }

    @Test func searchesVisitsByWord() {
        let history = History(file: nil)
        history.visit(bears, title: "Brown bears")
        history.visit(URL(string: "https://example.com/100%25")!, title: "Example 100%")
        #expect(history.visits(matching: "BROWN bears.org").count == 1)
        #expect(history.visits(matching: "100%").count == 1)
        #expect(history.visits(matching: "brown example").isEmpty)
    }

    @Test func forgets() {
        let history = History(file: nil)
        history.visit(bears, at: .now.addingTimeInterval(-7200))
        history.visit(bears)
        history.visit(URL(string: "https://example.com/")!)
        history.remove(since: .now.addingTimeInterval(-3600))
        #expect(history.pages.count == 1)
        #expect(history.pages[bears.absoluteString]?.visits == 1)
        if let visit = history.visits().first { history.remove(visit) }
        #expect(history.pages.isEmpty)
    }

    @Test func forgetsAfterAYear() {
        let folder = folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "history.sqlite")
        History(file: file).visit(bears, at: .now.addingTimeInterval(-400 * 86_400))
        #expect(History(file: file).pages.isEmpty)
    }

    @Test func onlyKeepsWebPages() {
        let history = History(file: nil)
        history.visit(URL(string: "about:blank")!)
        history.visit(URL(string: "file:///etc/hosts")!)
        #expect(history.pages.isEmpty)
    }

    @Test func startsAgainWhenTheFileIsBroken() throws {
        let folder = folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appending(path: "history.sqlite")
        try Data(repeating: 65, count: 8192).write(to: file)
        let history = History(file: file)
        history.visit(bears)
        #expect(History(file: file).pages.count == 1)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path()).contains { $0.contains("broken") })
    }

    @Test func topSitesListEachSiteOnce() {
        let history = History(file: nil)
        for _ in 0..<3 { history.visit(bears) }
        history.visit(URL(string: "https://bears.org/")!)
        history.visit(URL(string: "http://localhost:3000/")!)
        history.visit(URL(string: "http://localhost:4000/")!)
        let top = history.topSites(5).map(\.url.absoluteString)
        #expect(top.first == "https://bears.org/")
        #expect(top.count == 3)
    }

    @Test func keepsBookmarksOnce() {
        let folder = folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "bookmarks.json")
        let bookmarks = Bookmarks(file: file)
        bookmarks.add(bears, title: "Bears")
        bookmarks.add(URL(string: "https://bears.org/brown#top")!, title: "Again")
        #expect(bookmarks.add([Bookmark(title: "New", url: URL(string: "https://new.org")!, folder: "Work"), Bookmark(title: "Old", url: bears)]) == 1)
        let again = Bookmarks(file: file)
        #expect(again.items.map(\.title) == ["Bears", "New"])
        #expect(again.folders == ["Work"])
    }

    @Test func neverOverwritesBookmarksItCannotRead() throws {
        let folder = folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appending(path: "bookmarks.json")
        try Data("not json".utf8).write(to: file)
        Bookmarks(file: file).add(bears, title: "Bears")
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path())
        #expect(names.contains { $0.contains("broken") })
    }
}
