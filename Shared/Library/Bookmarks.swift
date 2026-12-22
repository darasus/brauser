import Foundation
import Observation

struct Bookmark: Codable, Identifiable, Equatable {
    var id = UUID()
    var title: String
    var url: URL
    /// The folder it is in; empty for none.
    var folder = ""
    var added = Date.now
}

/// The saved pages, newest last, in one readable file.
@Observable
final class Bookmarks {
    static let shared = Bookmarks(file: History.isTesting ? nil : .brauserSupport.appending(path: "bookmarks.json", directoryHint: .notDirectory))

    private(set) var items: [Bookmark] = []
    @ObservationIgnored private let file: URL?

    init(file: URL?) {
        self.file = file
        guard let file, let data = try? Data(contentsOf: file) else { return }
        if let items = try? JSONDecoder().decode([Bookmark].self, from: data) {
            self.items = items
        } else {
            // Never write over bookmarks that couldn't be read.
            try? FileManager.default.moveItem(at: file, to: file.appendingPathExtension("broken-\(Int(Date.now.timeIntervalSince1970))"))
        }
    }

    var folders: [String] { Array(Set(items.map(\.folder))).filter { !$0.isEmpty }.sorted { $0.localizedStandardCompare($1) == .orderedAscending } }

    /// A page counts as the same with or without its "#part".
    private static func key(_ url: URL) -> String {
        url.absoluteString.split(separator: "#", maxSplits: 1).first.map(String.init) ?? url.absoluteString
    }

    func bookmark(for url: URL?) -> Bookmark? {
        guard let url else { return nil }
        let key = Self.key(url)
        return items.first { Self.key($0.url) == key }
    }

    @discardableResult
    func add(_ url: URL, title: String, folder: String = "") -> Bookmark {
        if let known = bookmark(for: url) { return known }
        let bookmark = Bookmark(title: title.isEmpty ? Address.short(url) : title, url: url, folder: folder)
        items.append(bookmark)
        save()
        return bookmark
    }

    /// Adds what isn't there yet. Returns how many that were.
    @discardableResult
    func add(_ others: [Bookmark]) -> Int {
        var known = Set(items.map { Self.key($0.url) })
        let new = others.filter { known.insert(Self.key($0.url)).inserted }
        guard !new.isEmpty else { return 0 }
        items += new
        save()
        return new.count
    }

    func update(_ bookmark: Bookmark) {
        guard let index = items.firstIndex(where: { $0.id == bookmark.id }) else { return }
        items[index] = bookmark
        save()
    }

    func remove(_ bookmark: Bookmark) {
        items.removeAll { $0.id == bookmark.id }
        save()
    }

    private func save() {
        guard let file else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
        try? encoder.encode(items).write(to: file, options: .atomic)
    }
}
