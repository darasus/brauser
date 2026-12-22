import Foundation

/// One line in the list above the bar.
struct Suggestion: Identifiable, Equatable {
    enum Target: Equatable {
        case page(URL)
        case search(String)
        case tab(UUID)
        case action(BrowserAction)
    }

    enum Source: String { case typed, tab, bookmark, history, search, action }

    let source: Source
    let target: Target
    let title: String
    var detail = ""
    var icon: URL?

    var id: String {
        switch target {
        case .page(let url): "page \(url.absoluteString)"
        case .search(let text): "search \(text)"
        case .tab(let id): "tab \(id)"
        case .action(let action): "action \(action.rawValue)"
        }
    }

    /// What the bar shows while this line is selected with the arrow keys.
    var text: String? {
        switch target {
        case .page(let url): Address.short(url)
        case .search(let text): text
        case .tab, .action: nil
        }
    }
}

/// Works out what someone means while they type. No state and no network: the bar gives it
/// everything it looks through.
enum Suggestions {
    struct OpenTab {
        var id: UUID
        var title: String
        var url: URL
        var icon: URL?
    }

    struct Sources {
        var tabs: [OpenTab] = []
        var bookmarks: [Bookmark] = []
        var history: [History.Page] = []
        /// What the search engine suggests for this text.
        var searches: [String] = []
        var actions: [BrowserAction] = []
    }

    struct Result: Equatable {
        var rows: [Suggestion] = []
        /// The whole address the text is the start of, to fill in behind the cursor.
        var completion: String?
    }

    static let limit = 8

    /// `completes` is false right after deleting: filling in again what was just deleted is maddening.
    static func make(for typed: String, from sources: Sources, engine: SearchEngine, completes: Bool = true, now: Date = .now) -> Result {
        let text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return Result() }
        var result = Result()
        var seen: Set<String> = []
        func add(_ row: Suggestion) {
            var key = row.id
            if case .page(let url) = row.target { key = Address.short(url).lowercased() }
            if case .search(let words) = row.target { key = "search \(words.lowercased())" }
            if seen.insert(key).inserted { result.rows.append(row) }
        }

        let places = places(from: sources, now: now)
        let search = Suggestion(source: .typed, target: .search(text), title: text, detail: "Search \(engine.name)")

        // The first line is what Return does.
        if completes, typed.last?.isWhitespace != true, let hit = completion(of: text, in: places) {
            result.completion = text + hit.text.dropFirst(text.count)
            add(Suggestion(source: hit.source, target: .page(hit.url), title: hit.title.isEmpty ? hit.text : hit.title,
                           detail: hit.title.isEmpty ? "" : hit.text, icon: hit.icon))
            add(search)
        } else if let url = Address.url(typed: text) {
            let known = places.first { $0.text.lowercased() == Address.short(url).lowercased() }
            add(Suggestion(source: .typed, target: .page(url), title: Address.short(url), detail: known?.title ?? "Open", icon: known?.icon))
            add(search)
        } else {
            add(search)
        }

        let words = text.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        for tab in sources.tabs where matches(words, tab.title, Address.short(tab.url)) > 0 {
            guard result.rows.count(where: { $0.source == .tab }) < 2 else { break }
            add(Suggestion(source: .tab, target: .tab(tab.id), title: tab.title, detail: "Switch to Tab", icon: tab.icon))
        }
        for action in sources.actions where action.matches(words) {
            guard result.rows.count(where: { $0.source == .action }) < 2 else { break }
            add(Suggestion(source: .action, target: .action(action), title: action.title, detail: action.shortcut))
        }
        let ranked = places.map { ($0, matches(words, $0.title, $0.text) * $0.weight) }.filter { $0.1 > 0 }.sorted { $0.1 > $1.1 }
        // Leave room for what the search engine thinks.
        let room = sources.searches.isEmpty ? limit : limit - min(3, sources.searches.count)
        for (place, _) in ranked.prefix(limit) where result.rows.count < room {
            add(Suggestion(source: place.source, target: .page(place.url), title: place.title.isEmpty ? place.text : place.title,
                           detail: place.text, icon: place.icon))
        }
        for words in sources.searches where result.rows.count < limit {
            add(Suggestion(source: .search, target: .search(words), title: words))
        }
        return result
    }

    /// What to show before anything is typed: the sites used most.
    static func start(topSites: [History.Page]) -> [Suggestion] {
        topSites.map { page in
            Suggestion(source: .history, target: .page(page.url), title: page.title.isEmpty ? page.text : page.title,
                       detail: page.text, icon: page.icon)
        }
    }

    // MARK: Matching

    private struct Place {
        var source: Suggestion.Source
        var url: URL
        var title: String
        /// The address as people type it.
        var text: String
        var icon: URL?
        var weight: Double
    }

    private static func places(from sources: Sources, now: Date) -> [Place] {
        let icons = Dictionary(sources.history.map { ($0.text, $0) }, uniquingKeysWith: { first, _ in first })
        let bookmarks = sources.bookmarks.map { bookmark in
            let text = Address.short(bookmark.url), page = icons[text]
            return Place(source: .bookmark, url: bookmark.url, title: bookmark.title, text: text, icon: page?.icon,
                         weight: 6 + (page?.weight(now: now) ?? 0))
        }
        return bookmarks + sources.history.map {
            Place(source: .history, url: $0.url, title: $0.title, text: $0.text, icon: $0.icon, weight: $0.weight(now: now))
        }
    }

    /// The best address that starts with `text`: a whole site until a slash is typed, then pages in it.
    private static func completion(of text: String, in places: [Place]) -> Place? {
        guard !text.contains(where: \.isWhitespace), !text.contains("://") else { return nil }
        let lower = text.lowercased()
        let wantsPath = text.contains("/")
        var best: [String: Place] = [:]
        for place in places {
            guard place.text.lowercased().hasPrefix(lower) else { continue }
            var place = place
            if !wantsPath, let slash = place.text.firstIndex(where: { "/?#".contains($0) }) {
                // A page deep in a site stands for the site.
                let host = String(place.text[..<slash])
                guard var parts = URLComponents(url: place.url, resolvingAgainstBaseURL: false), host.count >= text.count else { continue }
                parts.path = "/"; parts.query = nil; parts.fragment = nil
                guard let front = parts.url else { continue }
                place.url = front
                place.text = host
                place.title = ""
            }
            if let known = best[place.text] {
                place.weight += known.weight
                if place.title.isEmpty { place.title = known.title }
                if known.source == .bookmark { place.source = .bookmark }
                place.icon = place.icon ?? known.icon
            }
            best[place.text] = place
        }
        return best.values.max { ($0.weight, $1.text) < ($1.weight, $0.text) }
    }

    /// How well every word fits: 0 when one doesn't. The start of a site's name counts most,
    /// then the start of a word, then anywhere.
    static func matches(_ words: [String], _ title: String, _ address: String) -> Double {
        let title = title.lowercased(), address = address.lowercased()
        var score = 1.0
        for word in words {
            if address.hasPrefix(word) { score *= 4 }
            else if startsWord(word, in: title) { score *= 3 }
            else if startsWord(word, in: address) { score *= 2 }
            else if word.count > 2, title.contains(word) || address.contains(word) { score *= 1 }
            else { return 0 }
        }
        return score
    }

    private static func startsWord(_ word: String, in text: String) -> Bool {
        var from = text.startIndex
        while let found = text.range(of: word, range: from..<text.endIndex) {
            if found.lowerBound == text.startIndex || !text[text.index(before: found.lowerBound)].isLetter { return true }
            from = found.upperBound
        }
        return false
    }
}

/// Asks the search engine what others look for. Only words that read as a search are sent,
/// never an address, never from a private window, and without cookies.
enum SearchSuggestions {
    static let key = "searchSuggestions"
    static var isOn: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 3
        configuration.httpShouldSetCookies = false
        return URLSession(configuration: configuration)
    }()

    static func isSearch(_ text: String) -> Bool {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (2...80).contains(text.count), Address.url(typed: text) == nil else { return false }
        return !text.contains("://") && !text.contains("@") && !text.lowercased().hasPrefix("localhost")
    }

    static func fetch(_ text: String, from engine: SearchEngine) async -> [String] {
        guard isSearch(text), let url = engine.suggestionsURL(for: text),
              let (data, response) = try? await session.data(from: url), (response as? HTTPURLResponse)?.statusCode == 200
        else { return [] }
        return read(data, for: text)
    }

    /// Every engine answers `["words", ["suggestion", …], …]`.
    static func read(_ data: Data, for text: String) -> [String] {
        guard let answer = try? JSONSerialization.jsonObject(with: data) as? [Any], answer.count > 1,
              let words = answer[1] as? [String] else { return [] }
        let typed = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return Array(words.filter { !$0.isEmpty && $0.lowercased() != typed }.prefix(5))
    }
}
