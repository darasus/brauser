import Foundation
import Observation
import SwiftUI

/// A glass card shown above the address bar.
enum Card: Equatable {
    case downloads
}

/// One window: its tabs, its address bar, and what is open above it.
@Observable
final class AppModel {
    let browser = BrowserModel()
    let bar = BarModel()

    /// Short feedback shown in the bar for a moment.
    private(set) var status: String?
    var card: Card?
    /// The list of tabs down the side of the window.
    private(set) var showsTabs = UserDefaults.standard.bool(forKey: "showsTabs")
    /// How wide the list of tabs is. Drag its edge to change it.
    private(set) var tabsWidth: CGFloat = {
        let saved = UserDefaults.standard.double(forKey: "tabsWidth")
        return saved > 0 ? min(max(saved, TabsList.widths.lowerBound), TabsList.widths.upperBound) : TabsList.defaultWidth
    }()

    @ObservationIgnored private var statusTask: Task<Void, Never>?

    var isPrivate: Bool { false }

    init() {
        LeftoverAPIKey.delete()
        bar.app = self
        Autofill.shared.onStatus = { [weak self] text in self?.show(text, for: .seconds(3)) }
        browser.onStatus = { [weak self] text in self?.show(text, for: .seconds(3)) }
    }

    // MARK: Going places

    /// Opens an address someone typed or picked.
    func go(to url: URL, _ destination: BarModel.Destination = .thisTab) {
        if destination == .newTab, !browser.active.isBlank {
            browser.open(url, typed: true)
        } else {
            browser.active.load(url, typed: true)
        }
    }

    func show(tab id: UUID) {
        guard let tab = browser.tabs.first(where: { $0.id == id }) else { return }
        // Coming from an empty tab, that one has done its work.
        let left = browser.active
        browser.select(tab)
        if left.isBlank, left.id != id { browser.close(left) }
    }

    /// ⌘T: the bar opens, and the tab comes once there is somewhere to go.
    func newTab() {
        card = nil
        bar.open(.newTab)
    }

    func suggestionSources(searches: [String]) -> Suggestions.Sources {
        let active = browser.active
        return Suggestions.Sources(
            tabs: browser.tabs.compactMap { tab in
                guard tab.id != active.id, !tab.isBlank, let url = tab.address else { return nil }
                return .init(id: tab.id, title: tab.displayTitle, url: url, icon: tab.iconURL)
            },
            bookmarks: Bookmarks.shared.items,
            history: Array(History.shared.pages.values),
            searches: searches,
            actions: BrowserAction.allCases.filter(canPerform)
        )
    }

    // MARK: Actions

    func canPerform(_ action: BrowserAction) -> Bool {
        switch action {
        case .closeTab, .newTab, .toggleTabs, .downloads: true
        case .reopenTab: false
        case .reload, .copyLink: !browser.active.isBlank
        case .addBookmark: browser.active.address.map(History.isWorthKeeping) ?? false
        }
    }

    func perform(_ action: BrowserAction) {
        bar.close()
        guard canPerform(action) else { return }
        switch action {
        case .newTab: newTab()
        case .closeTab: browser.closeActiveTab()
        case .reopenTab: break
        case .toggleTabs: toggleTabs()
        case .reload: browser.active.reload()
        case .copyLink: copyLink()
        case .addBookmark: toggleBookmark()
        case .downloads: card = .downloads
        }
    }

    var isBookmarked: Bool { Bookmarks.shared.bookmark(for: browser.active.address) != nil }

    func toggleBookmark() {
        guard let url = browser.active.address else { return }
        if let known = Bookmarks.shared.bookmark(for: url) {
            Bookmarks.shared.remove(known)
            show("Bookmark removed")
        } else {
            Bookmarks.shared.add(url, title: browser.active.title)
            show("Bookmarked")
        }
    }

    private func copyLink() {
        guard let url = browser.active.address else { return }
        Clipboard.copy(url.absoluteString)
        show("Link copied")
    }

    /// Escape: close whatever is open above the bar, one thing at a time.
    func cancel() {
        Autofill.shared.cancel()
        if let question = browser.active.questions.first {
            browser.active.answer(question, .no)
        } else if bar.isOpen {
            bar.close()
        } else if card != nil {
            card = nil
        } else if browser.active.isLoading {
            browser.active.stop()
        }
    }

    func dismissCard() { card = nil }

    // MARK: The list of tabs

    /// Sets the list's width while its edge is dragged; `save` once the drag ends.
    func resizeTabs(to width: CGFloat, save: Bool = false) {
        tabsWidth = min(max(width, TabsList.widths.lowerBound), TabsList.widths.upperBound)
        if save { UserDefaults.standard.set(Double(tabsWidth), forKey: "tabsWidth") }
    }

    func toggleTabs() {
        withAnimation(.snappy(duration: 0.26)) { showsTabs.toggle() }
        UserDefaults.standard.set(showsTabs, forKey: "showsTabs")
    }

    // MARK: Messages

    func show(_ message: String, for duration: Duration = .seconds(2.5)) {
        status = message
        statusTask?.cancel()
        statusTask = Task { [weak self] in
            try? await Task.sleep(for: duration)
            guard !Task.isCancelled else { return }
            self?.status = nil
        }
    }
}

/// Versions with voice kept an OpenAI API key. Nothing uses it any more, so it is deleted.
private enum LeftoverAPIKey {
    static func delete() {
        let done = "deletedOpenAIKey"
        guard !UserDefaults.standard.bool(forKey: done) else { return }
        // Only the data-protection keychain: older builds' item in the login keychain can't be
        // touched without macOS asking for the password.
        let status = SecItemDelete([
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: "com.darasus.brauser.openai",
            kSecAttrAccount: "api-key",
            kSecUseDataProtectionKeychain: true,
        ] as CFDictionary)
        let file = URL.applicationSupportDirectory.appending(path: "Brauser/openai-key", directoryHint: .notDirectory)
        try? FileManager.default.removeItem(at: file)
        let gone = [errSecSuccess, errSecItemNotFound, errSecMissingEntitlement].contains(status)
            && !FileManager.default.fileExists(atPath: file.path(percentEncoded: false))
        if gone { UserDefaults.standard.set(true, forKey: done) }
    }
}
