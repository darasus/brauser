import Foundation
import Observation

/// The pages visited, kept for a year. Private windows never write here.
@Observable
final class History {
    static let shared = History(file: isTesting ? nil : .brauserSupport.appending(path: "history.sqlite", directoryHint: .notDirectory))

    /// The tests run inside the app; they must not see or change what is really there.
    static let isTesting = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil

    /// One address, however often it was visited.
    struct Page: Identifiable, Equatable {
        let id: Int64
        let url: URL
        /// The address as people type it; worked out once, since typing looks through all of them.
        let text: String
        var title: String
        var icon: URL?
        var visits: Int
        /// How often the address was typed or picked in the bar, which says more than a click.
        var typed: Int
        var last: Date

        init(id: Int64, url: URL, title: String, icon: URL? = nil, visits: Int, typed: Int, last: Date) {
            self.id = id
            self.url = url
            text = Address.short(url)
            self.title = title
            self.icon = icon
            self.visits = visits
            self.typed = typed
            self.last = last
        }

        /// How likely this is what someone wants: often, and lately.
        func weight(now: Date = .now) -> Double {
            let days = max(0, now.timeIntervalSince(last)) / 86_400
            return Double(visits + 4 * typed) * pow(0.5, days / 14) + 0.01
        }
    }

    struct Visit: Identifiable, Equatable {
        let id: Int64
        let url: URL
        let title: String
        let icon: URL?
        let date: Date
    }

    /// Every page by its address, for suggestions while typing.
    private(set) var pages: [String: Page] = [:]
    /// Goes up with each change, so an open history list knows to look again.
    private(set) var version = 0

    @ObservationIgnored private let database: Database
    private static let kept: TimeInterval = 365 * 86_400

    init(file: URL?) {
        database = Database(file: file)
        database.run("""
        CREATE TABLE IF NOT EXISTS pages (
          id INTEGER PRIMARY KEY, url TEXT NOT NULL UNIQUE, title TEXT NOT NULL DEFAULT '', icon TEXT,
          visits INTEGER NOT NULL DEFAULT 0, typed INTEGER NOT NULL DEFAULT 0, last REAL NOT NULL)
        """)
        database.run("CREATE TABLE IF NOT EXISTS visits (id INTEGER PRIMARY KEY, page INTEGER NOT NULL REFERENCES pages(id) ON DELETE CASCADE, date REAL NOT NULL)")
        database.run("CREATE INDEX IF NOT EXISTS visits_by_date ON visits(date)")
        database.run("CREATE INDEX IF NOT EXISTS visits_by_page ON visits(page)")
        remove(before: .now.addingTimeInterval(-Self.kept))
        load()
    }

    private func load() {
        let found = database.rows("SELECT id, url, title, icon, visits, typed, last FROM pages ORDER BY last DESC LIMIT 20000") { row -> Page? in
            guard let url = URL(string: row.text(1)) else { return nil }
            return Page(id: row.int(0), url: url, title: row.text(2), icon: URL(string: row.text(3)),
                        visits: Int(row.int(4)), typed: Int(row.int(5)), last: row.date(6))
        }
        pages = Dictionary(found.compactMap { page in page.map { ($0.url.absoluteString, $0) } }, uniquingKeysWith: { first, _ in first })
        version += 1
    }

    // MARK: Writing

    static func isWorthKeeping(_ url: URL) -> Bool { url.scheme == "http" || url.scheme == "https" }

    func visit(_ url: URL, title: String = "", typed: Bool = false, at date: Date = .now) {
        guard Self.isWorthKeeping(url) else { return }
        let key = url.absoluteString
        database.run("""
        INSERT INTO pages (url, title, visits, typed, last) VALUES (?1, ?2, 1, ?3, ?4)
        ON CONFLICT(url) DO UPDATE SET visits = visits + 1, typed = typed + ?3, last = ?4, title = CASE WHEN ?2 = '' THEN title ELSE ?2 END
        """, [.text(key), .text(title), .int(typed ? 1 : 0), .real(date.timeIntervalSince1970)])
        guard let id = database.rows("SELECT id FROM pages WHERE url = ?", [.text(key)], { $0.int(0) }).first else { return }
        database.run("INSERT INTO visits (page, date) VALUES (?, ?)", [.int(id), .real(date.timeIntervalSince1970)])
        var page = pages[key] ?? Page(id: id, url: url, title: "", icon: nil, visits: 0, typed: 0, last: date)
        page.visits += 1
        page.typed += typed ? 1 : 0
        page.last = date
        if !title.isEmpty { page.title = title }
        pages[key] = page
        version += 1
    }

    /// A page's title and icon arrive after the visit itself.
    func describe(_ url: URL, title: String? = nil, icon: URL? = nil) {
        let key = url.absoluteString
        guard var page = pages[key] else { return }
        if let title, !title.isEmpty, page.title != title {
            page.title = title
            database.run("UPDATE pages SET title = ? WHERE url = ?", [.text(title), .text(key)])
        }
        if let icon, page.icon != icon {
            page.icon = icon
            database.run("UPDATE pages SET icon = ? WHERE url = ?", [.text(icon.absoluteString), .text(key)])
        }
        if pages[key] != page { pages[key] = page }
    }

    // MARK: Reading

    /// Visits, newest first. `before` continues where an earlier page of them ended.
    func visits(matching text: String = "", before: Date = .distantFuture, limit: Int = 200) -> [Visit] {
        let words = text.split(whereSeparator: \.isWhitespace).map(String.init)
        let filter = words.map { _ in " AND (pages.title LIKE ? ESCAPE '\\' OR pages.url LIKE ? ESCAPE '\\')" }.joined()
        let values = words.flatMap { word -> [Database.Value] in
            let escaped = word.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "%", with: "\\%").replacingOccurrences(of: "_", with: "\\_")
            return [.text("%\(escaped)%"), .text("%\(escaped)%")]
        }
        return database.rows("""
        SELECT visits.id, pages.url, pages.title, pages.icon, visits.date FROM visits JOIN pages ON pages.id = visits.page
        WHERE visits.date < ?\(filter) ORDER BY visits.date DESC LIMIT \(limit)
        """, [.real(before.timeIntervalSince1970)] + values) { row -> Visit? in
            URL(string: row.text(1)).map { Visit(id: row.int(0), url: $0, title: row.text(2), icon: URL(string: row.text(3)), date: row.date(4)) }
        }.compactMap { $0 }
    }

    /// The sites used most, one line per site.
    func topSites(_ count: Int) -> [Page] {
        var best: [String: (page: Page, weight: Double)] = [:]
        let now = Date.now
        for page in pages.values {
            guard let host = page.url.host() else { continue }
            let key = host + ":\(page.url.port ?? 0)"
            let weight = page.weight(now: now)
            guard let known = best[key] else { best[key] = (page, weight); continue }
            // The site counts with all its pages; the shortest address is most likely its front page.
            let front = page.url.absoluteString.count < known.page.url.absoluteString.count ? page : known.page
            best[key] = (front, known.weight + weight)
        }
        return best.values.sorted { $0.weight > $1.weight }.prefix(count).map(\.page)
    }

    // MARK: Forgetting

    func remove(_ visit: Visit) {
        database.run("DELETE FROM visits WHERE id = ?", [.int(visit.id)])
        forgetUnvisited()
    }

    func remove(_ url: URL) {
        database.run("DELETE FROM pages WHERE url = ?", [.text(url.absoluteString)])
        load()
    }

    /// Every page of a site.
    func remove(site: URL) {
        for page in pages.values where page.url.host() == site.host() && page.url.port == site.port {
            database.run("DELETE FROM pages WHERE id = ?", [.int(page.id)])
        }
        load()
    }

    func remove(since date: Date) {
        database.run("DELETE FROM visits WHERE date >= ?", [.real(date.timeIntervalSince1970)])
        forgetUnvisited()
    }

    private func remove(before date: Date) {
        database.run("DELETE FROM visits WHERE date < ?", [.real(date.timeIntervalSince1970)])
        database.run("DELETE FROM pages WHERE id NOT IN (SELECT page FROM visits)")
    }

    private func forgetUnvisited() {
        database.run("DELETE FROM pages WHERE id NOT IN (SELECT page FROM visits)")
        database.run("UPDATE pages SET visits = (SELECT count(*) FROM visits WHERE page = pages.id), last = (SELECT max(date) FROM visits WHERE page = pages.id)")
        load()
    }
}
