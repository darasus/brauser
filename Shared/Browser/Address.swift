import Foundation

/// Reads what someone types in the address bar: an address to open, or words to search for.
enum Address {
    /// The address `text` stands for, or nil when it reads as a search.
    ///
    /// Capitals are kept, since they matter in a path. Hosts on this computer or the local
    /// network open over http, where development servers live; everything else over https.
    static func url(typed text: String) -> URL? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        let lower = text.lowercased()
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") {
            let encoded = text.replacingOccurrences(of: " ", with: "%20")
            guard let url = URL(string: encoded), url.host()?.isEmpty == false else { return nil }
            return url
        }
        guard !text.contains(where: \.isWhitespace) else { return nil }
        if lower == "about:blank" || lower.hasPrefix("file:///") { return URL(string: text) }

        let end = text.firstIndex { "/?#".contains($0) } ?? text.endIndex
        guard let (host, port) = split(String(text[..<end]).lowercased()) else { return nil }
        let scheme: String
        if isOnNetwork(host) || (port != nil && isLabel(host)) {
            scheme = "http"
        } else if looksLikeDomain(host) {
            scheme = "https"
        } else {
            return nil
        }
        return URL(string: "\(scheme)://\(text)")
    }

    /// True for a page served by this computer: `localhost`, `*.localhost`, 127.x.x.x and ::1.
    static func isLocal(_ url: URL?) -> Bool {
        guard let url, url.scheme == "http" || url.scheme == "https", let host = url.host(percentEncoded: false) else { return false }
        return isThisComputer(host.lowercased())
    }

    /// How an address reads in the bar: without the scheme, "www." and a lone slash.
    static func short(_ url: URL) -> String {
        var text = url.absoluteString.removingPercentEncoding ?? url.absoluteString
        for prefix in ["https://", "http://"] where text.hasPrefix(prefix) { text.removeFirst(prefix.count) }
        if text.hasPrefix("www.") { text.removeFirst(4) }
        if text.hasSuffix("/"), text.firstIndex(of: "/") == text.index(before: text.endIndex) { text.removeLast() }
        return text
    }

    /// Where a link goes, for someone deciding whether to click it: as it is sent, so nothing in
    /// it can pass for something else, and starting with the site.
    static func target(_ url: URL) -> String {
        // "bank.com@evil.org" goes to evil.org: the part before the @ is only a name to sign in with.
        var parts = url.host() == nil ? nil : URLComponents(url: url, resolvingAgainstBaseURL: false)
        parts?.percentEncodedUser = nil
        parts?.percentEncodedPassword = nil
        var text = parts?.string ?? url.absoluteString
        for prefix in ["https://", "http://"] where text.hasPrefix(prefix) { text.removeFirst(prefix.count) }
        return text.hasSuffix("/") && text.count(where: { $0 == "/" }) == 1 ? String(text.dropLast()) : text
    }

    // MARK: Hosts

    static func isThisComputer(_ host: String) -> Bool {
        let host = host.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        if host == "localhost" || host.hasSuffix(".localhost") || host == "::1" || host == "0.0.0.0" { return true }
        return ipv4(host)?.first == 127
    }

    /// This computer, an IP address, or a name only a local network has.
    private static func isOnNetwork(_ host: String) -> Bool {
        if isThisComputer(host) || ipv4(host) != nil || host.hasPrefix("[") { return true }
        return [".local", ".test", ".internal", ".lan"].contains { host.hasSuffix($0) && host.count > $0.count }
    }

    /// "example.com:8080" → ("example.com", 8080); nil when it can't be a host.
    private static func split(_ authority: String) -> (host: String, port: Int?)? {
        var host = authority, port: Int?
        if authority.hasPrefix("[") {
            guard let close = authority.firstIndex(of: "]") else { return nil }
            host = String(authority[...close])
            guard host.count > 2, host.dropFirst().dropLast().allSatisfy({ $0.isHexDigit || $0 == ":" || $0 == "." }) else { return nil }
            let rest = authority[authority.index(after: close)...]
            if rest.isEmpty { return (host, nil) }
            guard rest.hasPrefix(":") else { return nil }
            port = Int(rest.dropFirst())
        } else if let colon = authority.lastIndex(of: ":") {
            host = String(authority[..<colon])
            port = Int(authority[authority.index(after: colon)...])
        } else {
            return host.isEmpty ? nil : (host, nil)
        }
        guard let port, (1...65535).contains(port), !host.isEmpty else { return nil }
        return (host, port)
    }

    private static func ipv4(_ host: String) -> [Int]? {
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return nil }
        let numbers = parts.compactMap { $0.allSatisfy(\.isASCII) ? Int($0) : nil }
        return numbers.count == 4 && numbers.allSatisfy((0...255).contains) ? numbers : nil
    }

    private static func isLabel(_ label: some StringProtocol) -> Bool {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        return !label.isEmpty && label.unicodeScalars.allSatisfy(allowed.contains)
    }

    /// Endings people type that are files, not top-level domains.
    private static let fileEndings: Set<String> = [
        "js", "ts", "jsx", "tsx", "json", "html", "htm", "css", "txt", "pdf", "exe", "swift", "java", "cpp", "yml", "yaml",
        "toml", "xml", "csv", "png", "jpg", "jpeg", "gif", "svg", "doc", "docx", "xls", "xlsx", "ppt", "pptx", "dmg", "env", "log",
    ]

    private static func looksLikeDomain(_ host: String) -> Bool {
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count >= 2, let ending = labels.last, ending.count >= 2, labels.allSatisfy(isLabel) else { return false }
        if ending.hasPrefix("xn--") { return true }
        return ending.unicodeScalars.allSatisfy(CharacterSet.letters.contains) && !fileEndings.contains(String(ending))
    }
}

/// Where words typed in the address bar are looked up.
enum SearchEngine: String, CaseIterable, Identifiable {
    case google, duckDuckGo, bing, brave, ecosia

    var id: String { rawValue }

    static let key = "searchEngine"
    static var current: SearchEngine {
        UserDefaults.standard.string(forKey: key).flatMap(SearchEngine.init) ?? .google
    }

    var name: String {
        switch self {
        case .google: "Google"
        case .duckDuckGo: "DuckDuckGo"
        case .bing: "Bing"
        case .brave: "Brave Search"
        case .ecosia: "Ecosia"
        }
    }

    private var address: String {
        switch self {
        case .google: "https://www.google.com/search?q="
        case .duckDuckGo: "https://duckduckgo.com/?q="
        case .bing: "https://www.bing.com/search?q="
        case .brave: "https://search.brave.com/search?q="
        case .ecosia: "https://www.ecosia.org/search?q="
        }
    }

    func url(for query: String) -> URL { URL(string: address + Self.encoded(query))! }

    /// Where the engine answers with suggestions for what is typed so far.
    func suggestionsURL(for query: String) -> URL? {
        let base = switch self {
        case .google: "https://suggestqueries.google.com/complete/search?client=firefox&ie=utf-8&oe=utf-8&q="
        case .duckDuckGo: "https://duckduckgo.com/ac/?type=list&q="
        case .bing: "https://api.bing.com/osjson.aspx?query="
        case .brave: "https://search.brave.com/api/suggest?q="
        case .ecosia: "https://ac.ecosia.org/autocomplete?type=list&q="
        }
        return URL(string: base + Self.encoded(query))
    }

    private static func encoded(_ query: String) -> String {
        query.trimmingCharacters(in: .whitespacesAndNewlines).addingPercentEncoding(withAllowedCharacters: .queryValue) ?? ""
    }
}

extension CharacterSet {
    /// Safe inside a query's value: like `urlQueryAllowed` but also escapes `&`, `=`, `+`, `#` and `?`.
    static let queryValue: CharacterSet = {
        var set = CharacterSet.urlQueryAllowed
        set.remove(charactersIn: "&=+#?")
        return set
    }()
}
