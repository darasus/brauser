import Foundation
import Observation

/// A tab as it is kept: enough to show it in the list, and WebKit's own state (the way back,
/// where it was scrolled to) for when it is opened again.
struct SavedTab: Codable, Equatable {
    var url: URL
    var title: String
    var icon: URL?
    var state: Data?
}

struct SavedWindow: Codable, Equatable {
    var tabs: [SavedTab] = []
    /// Which of `tabs` is on screen, when it isn't a pinned one.
    var active: Int?
    var activePin: UUID?
    /// Where the window is, as AppKit writes it.
    var frame: String?
}

/// The open windows and what was closed lately, so that Brauser starts where it stopped.
/// Private windows are listed, but nothing about them is written down.
@Observable
final class Session {
    static let shared = Session(file: History.isTesting ? nil : .brauserSupport.appending(path: "session.json", directoryHint: .notDirectory))

    /// Whether the windows of last time open again.
    static let restoresKey = "restoresWindows"

    enum Closed {
        case tab(SavedTab, index: Int, window: UUID)
        case window(SavedWindow)
    }

    private(set) var windows: [AppModel] = []
    private(set) var closed: [Closed] = []

    @ObservationIgnored private let file: URL?
    @ObservationIgnored private var saving: Task<Void, Never>?
    /// Nothing is written before the last session was read: an empty start must not replace it.
    @ObservationIgnored private var isReady = false
    /// Where a window is on screen. The Mac app fills this in.
    @ObservationIgnored var frame: (AppModel) -> String? = { _ in nil }

    init(file: URL?) { self.file = file }

    /// The windows of last time.
    func restore() -> [SavedWindow] {
        isReady = true
        guard UserDefaults.standard.object(forKey: Self.restoresKey) as? Bool ?? true else { return [] }
        guard let file, let data = try? Data(contentsOf: file) else { return [] }
        return (try? JSONDecoder().decode([SavedWindow].self, from: data)) ?? []
    }

    // MARK: Keeping

    func opened(_ window: AppModel) {
        windows.append(window)
        save()
    }

    func closed(_ window: AppModel) {
        guard let index = windows.firstIndex(where: { $0 === window }) else { return }
        if !window.isPrivate {
            var saved = window.browser.saved
            saved.frame = frame(window)
            if !saved.tabs.isEmpty { remember(.window(saved)) }
        }
        windows.remove(at: index)
        save()
    }

    func closed(_ tab: SavedTab, at index: Int, in window: UUID) { remember(.tab(tab, index: index, window: window)) }

    private func remember(_ item: Closed) {
        closed.append(item)
        if closed.count > 30 { closed.removeFirst() }
    }

    func takeLastClosed() -> Closed? { closed.popLast() }
    func forgetClosed() { closed = [] }

    /// Soon, and once for a burst of changes.
    func save() {
        guard isReady, file != nil, saving == nil else { return }
        saving = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            self?.saving = nil
            self?.saveNow()
        }
    }

    func saveNow() {
        guard isReady, let file else { return }
        let saved = windows.filter { !$0.isPrivate }.map { window in
            var saved = window.browser.saved
            saved.frame = frame(window)
            return saved
        }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(saved).write(to: file, options: .atomic)
    }
}
