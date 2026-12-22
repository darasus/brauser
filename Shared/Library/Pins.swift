import Foundation
import Observation

/// A site kept at the top of the list of tabs.
struct Pin: Codable, Identifiable, Equatable {
    var id = UUID()
    /// Where the pinned tab goes back to when it is closed.
    var url: URL
    var title: String
    var icon: URL?
}

/// The pinned tabs. Every window shows the same ones, each with pages of its own.
@Observable
final class Pins {
    static let shared = Pins(file: History.isTesting ? nil : .brauserSupport.appending(path: "pins.json", directoryHint: .notDirectory))

    private(set) var items: [Pin] = []
    @ObservationIgnored private let file: URL?
    @ObservationIgnored private var windows: [() -> BrowserModel?] = []

    init(file: URL?) {
        self.file = file
        guard let file, let data = try? Data(contentsOf: file) else { return }
        items = (try? JSONDecoder().decode([Pin].self, from: data)) ?? []
    }

    /// Tells this window about every change from now on.
    func add(window: BrowserModel) {
        windows.removeAll { $0() == nil }
        windows.append { [weak window] in window }
    }

    func add(_ pin: Pin, at index: Int? = nil) { change { $0.insert(pin, at: min(index ?? $0.count, $0.count)) } }
    func remove(_ id: UUID) { change { $0.removeAll { $0.id == id } } }

    func move(_ id: UUID, to index: Int) {
        change { items in
            guard let from = items.firstIndex(where: { $0.id == id }) else { return }
            let pin = items.remove(at: from)
            items.insert(pin, at: min(index, items.count))
        }
    }

    /// The icon is only known once the page has loaded.
    func describe(_ id: UUID, icon: URL, from host: String) {
        guard let index = items.firstIndex(where: { $0.id == id }), items[index].icon != icon,
              items[index].icon == nil || SiteDomain.sameSite(items[index].url.host() ?? "", host) else { return }
        items[index].icon = icon
        save()
    }

    private func change(_ edit: (inout [Pin]) -> Void) {
        let before = items
        edit(&items)
        guard items != before else { return }
        save()
        for window in windows { window()?.followPins() }
    }

    private func save() {
        guard let file else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(items).write(to: file, options: .atomic)
    }
}
