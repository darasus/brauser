import Foundation

/// Instant, rule-based parsing for common English commands. Anything it doesn't
/// recognise returns nil and goes to the on-device model.
enum FastMatcher {
    static func parse(_ raw: String) -> BrowserCommand? {
        let s = normalize(raw)
        guard !s.isEmpty else { return nil }

        if let command = exact[s] { return command }
        if let n = number(s) ?? captures(#"^(?:number|label) (.+)$"#, s).flatMap({ number($0[0]) }) {
            return .clickNumber(n)
        }

        // Scrolling
        if let m = captures(#"^(?:scroll |go |jump )?(?:to )?(?:the )?(top|bottom|end)(?: of (?:the |this )?page)?$"#, s) {
            return m[0] == "top" ? .scrollToTop : .scrollToBottom
        }
        if let m = captures(#"^scroll (up|down)(?: (a bit|a little|a little bit|slightly|a lot|lots|more|way down|way up))?$"#, s) {
            let up = m[0] == "up"
            let modifier = m.count > 1 ? m[1] : ""
            let amount: ScrollAmount = switch modifier {
            case "a bit", "a little", "a little bit", "slightly": .small
            case "a lot", "lots", "way down", "way up": .large
            default: .page
            }
            return .scroll(up: up, amount: amount)
        }
        if let m = captures(#"^(?:scroll|jump) to (?:the )?(.+?)(?: section)?$"#, s) {
            return .scrollTo(m[0])
        }

        // Tabs
        if let m = captures(#"^(?:open )?(?:a )?new tab(?: (?:with|for|and open|and go to|to) (.+))?$"#, s) {
            return .newTab(m.first)
        }
        if let m = captures(#"^(?:switch|go) to (?:the )?(.+?) tab$"#, s) {
            return .switchTab(m[0])
        }

        // Search
        if let m = captures(#"^(?:search|look up|google) (.+?) for (.+)$"#, s), isSearchSite(m[0]) {
            return .search(query: m[1], site: m[0])
        }
        if let m = captures(#"^(?:search|look up|google|find)(?: for)? (.+?) on (.+)$"#, s), isSearchSite(m[1]) {
            return .search(query: m[0], site: m[1])
        }
        if let m = captures(#"^(?:search|look up|google|search the web|search online)(?: for)? (.+)$"#, s) {
            return .search(query: m[0], site: nil)
        }

        // Navigation
        if let m = captures(#"^(?:open|go to|goto|visit|navigate to|take me to|load)(?: the)? (.+)$"#, s),
           URLResolver.isNavigable(m[0]) {
            return .open(m[0])
        }
        if URLResolver.looksLikeDomain(URLResolver.cleanSpoken(s)) {
            return .open(s)
        }

        // Clicking
        if let m = captures(#"^(?:click|tap|press|hit|select|choose|follow)(?: on)?(?: the)? (.+?)(?: (?:button|link|tab|item|option))?$"#, s) {
            if let n = number(m[0]) { return .clickNumber(n) }
            return .click(m[0])
        }

        // Typing
        if let m = captures(#"^(?:type|enter|write|fill in|put) (.+?) (?:into|in|on)(?: the)? (.+?)(?: field| box| input| bar)?$"#, s) {
            return .type(text: m[0], field: m[1])
        }
        if let m = captures(#"^(?:type|write|dictate) (.+)$"#, s) {
            return .type(text: m[0], field: nil)
        }

        // Find on page
        if let m = captures(#"^(?:find|find on page|look for|where is|where's|highlight) (.+)$"#, s) {
            return .find(m[0])
        }

        // Reading
        if captures(#"^read (?:this|it|that|the page|this page|the article|this article)?(?: (?:aloud|out loud|to me|for me))?$"#, s) != nil {
            return .readAloud
        }

        return nil
    }

    // MARK: Tables

    static let exact: [String: BrowserCommand] = {
        var table: [String: BrowserCommand] = [:]
        func add(_ command: BrowserCommand, _ phrases: String...) {
            for phrase in phrases { table[phrase] = command }
        }
        add(.back, "back", "go back", "previous page", "back page", "last page")
        add(.forward, "forward", "go forward")
        add(.reload, "reload", "refresh", "reload page", "refresh page", "reload the page", "refresh the page")
        add(.stop, "stop", "stop loading")
        add(.home, "home", "go home", "start page", "home page")
        add(.scroll(up: false, amount: .page), "scroll", "page down", "down")
        add(.scroll(up: true, amount: .page), "page up", "up")
        add(.zoomIn, "zoom in", "bigger", "larger", "make it bigger", "increase text size")
        add(.zoomOut, "zoom out", "smaller", "make it smaller", "decrease text size")
        add(.zoomReset, "reset zoom", "actual size", "normal size", "zoom reset")
        add(.showLabels, "show numbers", "show labels", "show links", "label links", "number links",
            "label everything", "numbers", "labels")
        add(.hideLabels, "hide numbers", "hide labels", "clear labels", "remove numbers", "no numbers")
        add(.summarize, "summarize", "summarise", "summarize this", "summarise this", "summarize this page",
            "summarise this page", "summarize the page", "tldr", "tl dr", "what is this page about",
            "whats this page about", "what's this page about", "what is this about", "give me a summary")
        add(.readAloud, "read", "read aloud", "read it", "read this", "read to me")
        add(.stopReading, "stop reading", "be quiet", "quiet", "silence", "shut up", "stop talking")
        add(.newTab(nil), "new tab", "open new tab", "open a new tab")
        add(.closeTab, "close tab", "close this tab", "close the tab")
        add(.nextTab, "next tab")
        add(.previousTab, "previous tab", "last tab")
        add(.playPause, "play", "pause", "play video", "pause video", "resume", "play the video", "pause the video")
        add(.showDownloads, "downloads", "show downloads", "show my downloads", "open downloads", "my downloads")
        add(.downloadPage, "download this", "download this page", "download this file", "download this pdf",
            "download the pdf", "download the file", "save this file", "save this pdf")
        add(.toggleFullScreen, "full screen", "fullscreen", "exit full screen", "toggle full screen", "leave full screen")
        add(.help, "help", "what can i say", "commands", "show commands", "what can you do")
        add(.submit, "submit", "submit form", "submit the form", "press enter", "hit enter", "enter", "go")
        add(.confirm, "yes", "yeah", "yep", "yup", "confirm", "do it", "ok", "okay", "sure", "go ahead",
            "да", "ja", "oui", "sí", "si", "jawel", "ага")
        add(.cancel, "no", "nope", "cancel", "never mind", "nevermind", "dont", "don't",
            "нет", "nee", "non", "nein", "отмена")
        return table
    }()

    static let numberWords: [String: Int] = [
        "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8,
        "nine": 9, "ten": 10, "eleven": 11, "twelve": 12, "thirteen": 13, "fourteen": 14,
        "fifteen": 15, "sixteen": 16, "seventeen": 17, "eighteen": 18, "nineteen": 19, "twenty": 20,
        "first": 1, "second": 2, "third": 3, "fourth": 4, "fifth": 5,
        "to": 2, "too": 2, "for": 4, "won": 1,
    ]

    // MARK: Helpers

    /// Reads a spoken answer to a yes/no question: true, false, or nil if it's neither.
    static func confirmation(_ raw: String) -> Bool? {
        let s = normalize(raw)
        if let exactAnswer = exact[s] {
            if exactAnswer == .confirm { return true }
            if exactAnswer == .cancel { return false }
        }
        let first = s.split(separator: " ").first.map(String.init) ?? ""
        let yes: Set = ["yes", "yeah", "yep", "yup", "sure", "ok", "okay", "confirm", "да", "ja", "oui", "sí", "si", "jawel"]
        let no: Set = ["no", "nope", "cancel", "don't", "dont", "stop", "нет", "nee", "non", "nein", "отмена"]
        if yes.contains(first) { return true }
        if no.contains(first) { return false }
        return nil
    }

    static func number(_ s: String) -> Int? {
        if let n = Int(s), n > 0 { return n }
        // Avoid treating "to"/"for" as numbers unless they stand alone after "number".
        if ["to", "too", "for", "won", "first", "second", "third", "fourth", "fifth"].contains(s) { return nil }
        return numberWords[s]
    }

    static func isSearchSite(_ s: String) -> Bool {
        URLResolver.searchSites[URLResolver.cleanSpoken(s)] != nil
    }

    static func normalize(_ raw: String) -> String {
        var s = raw.lowercased()
            .replacingOccurrences(of: "’", with: "'")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        while let last = s.last, ".,!?;:".contains(last) { s.removeLast() }
        s = s.replacingOccurrences(of: ",", with: "")
        let fillers = ["hey brauser ", "brauser ", "please ", "can you ", "could you ", "would you ",
                       "i want to ", "i'd like to ", "let's ", "now ", "ok ", "okay "]
        var changed = true
        while changed {
            changed = false
            for filler in fillers where s.hasPrefix(filler) {
                s.removeFirst(filler.count)
                changed = true
            }
        }
        if s.hasSuffix(" please") { s.removeLast(7) }
        if s.hasSuffix(" for me") && !s.hasPrefix("read") { s.removeLast(7) }
        return s.split(separator: " ").joined(separator: " ")
    }

    /// Captured groups of a full-string regex match, skipping groups that didn't take part.
    static func captures(_ pattern: String, _ s: String) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: s, range: NSRange(s.startIndex..., in: s))
        else { return nil }
        var groups: [String] = []
        for i in 1..<max(match.numberOfRanges, 1) {
            if let range = Range(match.range(at: i), in: s) {
                groups.append(String(s[range]).trimmingCharacters(in: .whitespaces))
            }
        }
        return groups
    }
}
