import Foundation

/// Reads bookmarks other browsers wrote: Chrome's own file (Dia, Arc, Edge and Brave use the
/// same), Safari's, and the HTML file every browser can export.
enum BookmarkImport {
    enum Problem: LocalizedError {
        case unreadable
        var errorDescription: String? { "This file has no bookmarks Brauser can read." }
    }

    static func read(_ data: Data) throws -> [Bookmark] {
        let found = chrome(data) ?? safari(data) ?? html(data)
        guard let found, !found.isEmpty else { throw Problem.unreadable }
        return found
    }

    private static func bookmark(_ title: String, _ address: String, _ path: [String], added: Date? = nil) -> Bookmark? {
        guard let url = URL(string: address.trimmingCharacters(in: .whitespacesAndNewlines)), History.isWorthKeeping(url), url.host() != nil else { return nil }
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return Bookmark(title: title.isEmpty ? Address.short(url) : title, url: url, folder: path.joined(separator: " / "), added: added ?? .now)
    }

    // MARK: Chrome

    private static func chrome(_ data: Data) -> [Bookmark]? {
        guard let file = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let roots = file["roots"] as? [String: Any] else { return nil }
        func read(_ node: [String: Any], _ path: [String]) -> [Bookmark] {
            let name = node["name"] as? String ?? ""
            if node["type"] as? String == "url" { return [bookmark(name, node["url"] as? String ?? "", path)].compactMap { $0 } }
            return (node["children"] as? [[String: Any]] ?? []).flatMap { child in
                read(child, child["type"] as? String == "folder" ? path + [child["name"] as? String ?? "Folder"] : path)
            }
        }
        // The bar first. The names of the roots themselves say nothing.
        return ["bookmark_bar", "other", "synced"].compactMap { roots[$0] as? [String: Any] }.flatMap { read($0, []) }
    }

    // MARK: Safari

    private static func safari(_ data: Data) -> [Bookmark]? {
        guard let file = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any], file["Children"] != nil else { return nil }
        let unnamed: Set<String> = ["BookmarksBar", "BookmarksMenu"]
        func read(_ node: [String: Any], _ path: [String]) -> [Bookmark] {
            if node["WebBookmarkType"] as? String == "WebBookmarkTypeLeaf" {
                let title = (node["URIDictionary"] as? [String: Any])?["title"] as? String
                return [bookmark(title ?? "", node["URLString"] as? String ?? "", path)].compactMap { $0 }
            }
            let name = node["Title"] as? String ?? ""
            let inside = name.isEmpty || unnamed.contains(name) ? path : path + [name == "com.apple.ReadingList" ? "Reading List" : name]
            return (node["Children"] as? [[String: Any]] ?? []).flatMap { read($0, inside) }
        }
        return read(file, [])
    }

    // MARK: HTML

    /// The format of 1996 that browsers still write: `<H3>` names a folder, the `<DL>` after it
    /// is what's inside, `<A HREF>` is a bookmark.
    private static func html(_ data: Data) -> [Bookmark]? {
        guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1),
              text.range(of: "<a ", options: .caseInsensitive) != nil else { return nil }
        let pattern = /<h3(?<attributes>[^>]*)>(?<folder>.*?)<\/h3>|<a\s(?<link>[^>]*)>(?<title>.*?)<\/a>|<dl[^>]*>|<\/dl>/
            .ignoresCase().dotMatchesNewlines()
        var found: [Bookmark] = [], path: [String?] = [], next: String?
        for match in text.matches(of: pattern) {
            if let folder = match.output.folder {
                // The bookmarks bar is where bookmarks normally are, not a folder.
                let isBar = match.output.attributes?.localizedCaseInsensitiveContains("PERSONAL_TOOLBAR_FOLDER=\"true\"") == true
                next = isBar ? nil : plain(folder)
            } else if let link = match.output.link {
                guard let address = String(link).firstMatch(of: /href\s*=\s*"([^"]*)"/.ignoresCase())?.output.1 else { continue }
                let added = String(link).firstMatch(of: /add_date\s*=\s*"(\d+)"/.ignoresCase()).flatMap { Double($0.output.1) }.map(Date.init(timeIntervalSince1970:))
                if let item = bookmark(plain(match.output.title ?? ""), plain(address), path.compactMap { $0 }, added: added) { found.append(item) }
            } else if match.output.0.hasPrefix("</") {
                _ = path.popLast()
            } else {
                path.append(next)
                next = nil
            }
        }
        return found
    }

    private static func plain(_ html: some StringProtocol) -> String {
        var text = String(html).replacing(/<[^>]*>/, with: "")
        for (code, character) in [("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"), ("&nbsp;", " "), ("&amp;", "&")] {
            text = text.replacingOccurrences(of: code, with: character)
        }
        return text
    }
}
