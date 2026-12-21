import Foundation

/// Turns spoken site names ("github", "apple dot com") and search requests into URLs.
enum URLResolver {
    /// Sites people name by voice, mapped to their address.
    static let knownSites: [String: String] = [
        "google": "https://www.google.com",
        "youtube": "https://www.youtube.com",
        "you tube": "https://www.youtube.com",
        "github": "https://github.com",
        "git hub": "https://github.com",
        "wikipedia": "https://www.wikipedia.org",
        "reddit": "https://www.reddit.com",
        "twitter": "https://x.com",
        "x": "https://x.com",
        "gmail": "https://mail.google.com",
        "google maps": "https://maps.google.com",
        "maps": "https://maps.google.com",
        "netflix": "https://www.netflix.com",
        "amazon": "https://www.amazon.com",
        "linkedin": "https://www.linkedin.com",
        "linked in": "https://www.linkedin.com",
        "hacker news": "https://news.ycombinator.com",
        "apple": "https://www.apple.com",
        "facebook": "https://www.facebook.com",
        "instagram": "https://www.instagram.com",
        "spotify": "https://open.spotify.com",
        "chatgpt": "https://chatgpt.com",
        "claude": "https://claude.ai",
        "stack overflow": "https://stackoverflow.com",
        "duckduckgo": "https://duckduckgo.com",
        "bing": "https://www.bing.com",
    ]

    /// Sites with their own search, keyed by spoken name. `%@` is the encoded query.
    static let searchSites: [String: String] = [
        "google": "https://www.google.com/search?q=%@",
        "web": "https://www.google.com/search?q=%@",
        "youtube": "https://www.youtube.com/results?search_query=%@",
        "you tube": "https://www.youtube.com/results?search_query=%@",
        "wikipedia": "https://en.wikipedia.org/w/index.php?search=%@",
        "github": "https://github.com/search?q=%@",
        "git hub": "https://github.com/search?q=%@",
        "amazon": "https://www.amazon.com/s?k=%@",
        "reddit": "https://www.reddit.com/search/?q=%@",
        "maps": "https://www.google.com/maps/search/%@",
        "google maps": "https://www.google.com/maps/search/%@",
        "images": "https://www.google.com/search?tbm=isch&q=%@",
        "google images": "https://www.google.com/search?tbm=isch&q=%@",
        "news": "https://news.google.com/search?q=%@",
        "duckduckgo": "https://duckduckgo.com/?q=%@",
        "bing": "https://www.bing.com/search?q=%@",
        "stack overflow": "https://stackoverflow.com/search?q=%@",
        "x": "https://x.com/search?q=%@",
        "twitter": "https://x.com/search?q=%@",
    ]

    static let defaultSearch = "https://www.google.com/search?q=%@"

    /// "apple dot com" → "apple.com", trims spaces and trailing punctuation.
    static func cleanSpoken(_ text: String) -> String {
        var s = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        s = s.replacingOccurrences(of: " dot ", with: ".")
        s = s.replacingOccurrences(of: " slash ", with: "/")
        while let last = s.last, ".,!?;:".contains(last) { s.removeLast() }
        if s.hasPrefix("the ") { s.removeFirst(4) }
        if s.hasSuffix(" website") { s.removeLast(8) }
        if s.hasSuffix(" site") { s.removeLast(5) }
        return s.trimmingCharacters(in: .whitespaces)
    }

    /// True if the text clearly names a website: a URL, a domain, or a known site.
    static func isNavigable(_ text: String) -> Bool {
        let s = cleanSpoken(text)
        if knownSites[s] != nil { return true }
        if s.hasPrefix("http://") || s.hasPrefix("https://") { return URL(string: s) != nil }
        return looksLikeDomain(s)
    }

    static func looksLikeDomain(_ s: String) -> Bool {
        let host = s.split(separator: "/", maxSplits: 1).first.map(String.init) ?? s
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count >= 2, let tld = labels.last, tld.count >= 2 else { return false }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-"))
        return labels.allSatisfy { !$0.isEmpty && $0.unicodeScalars.allSatisfy(allowed.contains) }
            && tld.unicodeScalars.allSatisfy(CharacterSet.letters.contains)
    }

    /// A web address typed as one: "https://…" or "example.com/Some/Path". Capitals are kept,
    /// since they matter in a path. Nil for anything with a space in it or that isn't an address.
    static func typedAddress(_ text: String) -> URL? {
        let s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty, !s.contains(" ") else { return nil }
        let lower = s.lowercased()
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") { return URL(string: s) }
        return looksLikeDomain(lower) ? URL(string: "https://" + s) : nil
    }

    /// URL for something the user wants to open. Falls back to "<word>.com" for a
    /// single word, and nil when it doesn't look like a site at all.
    static func url(for spoken: String) -> URL? {
        let s = cleanSpoken(spoken)
        guard !s.isEmpty else { return nil }
        if let known = knownSites[s] { return URL(string: known) }
        if s.hasPrefix("http://") || s.hasPrefix("https://") { return URL(string: s) }
        if looksLikeDomain(s) { return URL(string: "https://" + s) }
        let compact = s.replacingOccurrences(of: " ", with: "")
        if !s.contains(" ") || compact.count <= 16,
           compact.unicodeScalars.allSatisfy({ CharacterSet.alphanumerics.contains($0) || $0 == "-" }) {
            return URL(string: "https://\(compact).com")
        }
        return nil
    }

    /// Search URL for a query, optionally on a named site.
    static func searchURL(query: String, site: String? = nil) -> URL {
        let encoded = query.trimmingCharacters(in: .whitespaces)
            .addingPercentEncoding(withAllowedCharacters: .urlQueryValueAllowed) ?? query
        if let site {
            let key = cleanSpoken(site)
            if let template = searchSites[key] {
                return URL(string: template.replacingOccurrences(of: "%@", with: encoded))!
            }
            // Unknown site: search the web, scoped to it by name.
            return searchURL(query: "\(query) \(site)")
        }
        return URL(string: defaultSearch.replacingOccurrences(of: "%@", with: encoded))!
    }
}

extension CharacterSet {
    /// Query-value safe characters: like `urlQueryAllowed` but also escapes `&`, `=`, `+`, `#`.
    static let urlQueryValueAllowed: CharacterSet = {
        var set = CharacterSet.urlQueryAllowed
        set.remove(charactersIn: "&=+#?")
        return set
    }()
}
