import Testing
@testable import Brauser

struct FastMatcherTests {
    @Test(arguments: [
        ("go back", BrowserCommand.back),
        ("Back.", .back),
        ("please reload the page", .reload),
        ("scroll down", .scroll(up: false, amount: .page)),
        ("scroll up a bit", .scroll(up: true, amount: .small)),
        ("scroll to the top", .scrollToTop),
        ("go to the bottom of the page", .scrollToBottom),
        ("scroll to reviews", .scrollTo("reviews")),
        ("open github", .open("github")),
        ("go to apple dot com", .open("apple dot com")),
        ("nytimes.com", .open("nytimes.com")),
        ("search for pasta recipes", .search(query: "pasta recipes", site: nil)),
        ("search youtube for lofi beats", .search(query: "lofi beats", site: "youtube")),
        ("look up swift concurrency on github", .search(query: "swift concurrency", site: "github")),
        ("click sign in", .click("sign in")),
        ("click on the subscribe button", .click("subscribe")),
        ("tap 7", .clickNumber(7)),
        ("seven", .clickNumber(7)),
        ("number twelve", .clickNumber(12)),
        ("type hello world into the search field", .type(text: "hello world", field: "search")),
        ("type good morning", .type(text: "good morning", field: nil)),
        ("find pricing", .find("pricing")),
        ("show numbers", .showLabels),
        ("summarize this page", .summarize),
        ("read it aloud", .readAloud),
        ("new tab with wikipedia", .newTab("wikipedia")),
        ("switch to the github tab", .switchTab("github")),
        ("show my downloads", .showDownloads),
        ("download this PDF", .downloadPage),
        ("yes", .confirm),
        ("нет", .cancel),
    ])
    func parses(_ input: String, _ expected: BrowserCommand) {
        #expect(FastMatcher.parse(input) == expected)
    }

    @Test(arguments: [
        "open the first result",
        "what's the weather like in amsterdam",
        "найди рецепт борща",
    ])
    func leavesHarderCommandsToTheModel(_ input: String) {
        #expect(FastMatcher.parse(input) == nil)
    }
}

struct URLResolverTests {
    @Test func knownSites() {
        #expect(URLResolver.url(for: "github")?.absoluteString == "https://github.com")
        #expect(URLResolver.url(for: "Hacker News")?.absoluteString == "https://news.ycombinator.com")
    }

    @Test func spokenDomains() {
        #expect(URLResolver.url(for: "apple dot com")?.absoluteString == "https://apple.com")
        #expect(URLResolver.url(for: "nos.nl/nieuws")?.absoluteString == "https://nos.nl/nieuws")
        #expect(URLResolver.url(for: "figma")?.absoluteString == "https://figma.com")
    }

    @Test func notASite() {
        #expect(URLResolver.url(for: "the best pizza places near me") == nil)
        #expect(!URLResolver.isNavigable("the first result"))
    }

    @Test func typedAddressesOpenAsTyped() {
        #expect(URLResolver.typedAddress("https://en.wikipedia.org/wiki/Web_browser")?.absoluteString == "https://en.wikipedia.org/wiki/Web_browser")
        #expect(URLResolver.typedAddress(" nos.nl/Nieuws ")?.absoluteString == "https://nos.nl/Nieuws")
        #expect(URLResolver.typedAddress("github") == nil)
        #expect(URLResolver.typedAddress("open apple.com") == nil)
        #expect(URLResolver.typedAddress("what is this page about?") == nil)
    }

    @Test func searchURLs() {
        #expect(URLResolver.searchURL(query: "a&b").absoluteString == "https://www.google.com/search?q=a%26b")
        #expect(URLResolver.searchURL(query: "lofi", site: "YouTube").absoluteString == "https://www.youtube.com/results?search_query=lofi")
    }

    @Test func fallbackSearchesUnknownPhrases() {
        #expect(IntentEngine.fallback("best pizza in utrecht") == .search(query: "best pizza in utrecht", site: nil))
        #expect(IntentEngine.fallback("open the first result") == .click("the first result"))
    }
}
