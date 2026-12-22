import Foundation
import Observation
import SwiftUI

/// A glass card shown above the address bar.
enum Card: Equatable {
    case downloads, clearData, developerMode
}

/// One window: its tabs, its address bar, and what is open above it.
@Observable
final class AppModel {
    let browser: BrowserModel
    let bar = BarModel()
    let find = PageFind()

    /// Short feedback shown in the bar for a moment.
    private(set) var status: String?
    var card: Card?
    /// History or bookmarks, over the page.
    var library: LibrarySection?
    /// The list of tabs down the side of the window.
    private(set) var showsTabs = UserDefaults.standard.bool(forKey: "showsTabs")
    /// How wide the list of tabs is. Drag its edge to change it.
    private(set) var tabsWidth: CGFloat = {
        let saved = UserDefaults.standard.double(forKey: "tabsWidth")
        return saved > 0 ? min(max(saved, TabsList.widths.lowerBound), TabsList.widths.upperBound) : TabsList.defaultWidth
    }()

    @ObservationIgnored private var statusTask: Task<Void, Never>?

    var isPrivate: Bool { browser.isPrivate }

    /// Opens a window; the Mac app fills this in. The iPhone has one window.
    static var openWindow: ((AppModel, SavedWindow?) -> Void)?
    /// Closes this one.
    @ObservationIgnored var closeWindow: (() -> Void)?

    init(isPrivate: Bool = false, restoring saved: SavedWindow? = nil, adopting tab: Tab? = nil) {
        browser = BrowserModel(isPrivate: isPrivate, pins: .shared, restoring: saved, adopting: tab)
        LeftoverAPIKey.delete()
        bar.app = self
        find.app = self
        browser.onStatus = { [weak self] text in self?.show(text, for: .seconds(3)) }
        browser.onChange = { Session.shared.save() }
        browser.onClosed = { [weak browser] tab, index in
            guard let browser, !browser.isPrivate else { return }
            Session.shared.closed(tab, at: index, in: browser.id)
        }
    }

    /// The window is gone.
    func close() {
        Session.shared.closed(self)
        browser.closeEverything()
        if isPrivate, !Session.shared.windows.contains(where: \.isPrivate) { Downloads.shared.forgetPrivate() }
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

    /// Opens a page from another app, or from the history or the bookmarks.
    func open(_ url: URL, inNewTab: Bool) {
        library = nil
        go(to: url, inNewTab ? .newTab : .thisTab)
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
        case .closeTab, .newTab, .toggleTabs, .downloads, .history, .bookmarks: true
        case .newWindow, .newPrivateWindow: Self.openWindow != nil
        case .reopenTab: !isPrivate && !Session.shared.closed.isEmpty
        case .pinTab: !isPrivate && !browser.active.isBlank && browser.active.pin == nil
        case .moveTabToWindow: Self.openWindow != nil && browser.active.pin == nil && browser.regular.count > 1
        case .reload, .copyLink: !browser.active.isBlank
        case .clearData: true
        case .find: !browser.active.isBlank && browser.active.problem == nil
        case .printPage, .exportPDF: Self.hasPanels && !browser.active.isBlank && browser.active.problem == nil
        case .openFile, .developerMode: Self.hasPanels
        case .inspector: Self.hasPanels && DevMode.shared.isOn && !browser.active.isBlank
        case .addBookmark: browser.active.address.map(History.isWorthKeeping) ?? false
        }
    }

    func perform(_ action: BrowserAction) {
        // ⌘T and then ⌘W: the new tab isn't there yet, so only the bar goes away.
        let wasNewTab = bar.isOpen && bar.destination == .newTab
        bar.close()
        guard canPerform(action), !(action == .closeTab && wasNewTab) else { return }
        switch action {
        case .newTab: newTab()
        case .closeTab: closeTab()
        case .reopenTab: reopen()
        case .pinTab: withAnimation(.snappy(duration: 0.26)) { browser.pin(browser.active) }
        case .moveTabToWindow: moveToWindow(browser.active)
        case .newWindow: Self.openWindow?(AppModel(), nil)
        case .newPrivateWindow: Self.openWindow?(AppModel(isPrivate: true), nil)
        case .history: library = .history
        case .bookmarks: library = .bookmarks
        case .toggleTabs: toggleTabs()
        case .reload: browser.active.reload()
        case .copyLink: copyLink()
        case .addBookmark: toggleBookmark()
        case .downloads: card = .downloads
        case .clearData:
            library = nil
            card = .clearData
        case .find: find.open()
        case .developerMode:
            withAnimation(.smooth(duration: 0.35)) { DevMode.shared.isOn.toggle() }
            show(DevMode.shared.isOn ? "Developer Mode is on" : "Developer Mode is off")
        #if os(macOS)
        case .printPage: printPage()
        case .exportPDF: exportPDF()
        case .openFile: openFile()
        case .inspector: Inspector.toggle(browser.active)
        #else
        case .printPage, .exportPDF, .openFile, .inspector: break
        #endif
        }
    }

    #if os(macOS)
    private static let hasPanels = true
    #else
    private static let hasPanels = false
    #endif

    /// Bigger, smaller, or back to the usual size with 0. Remembered for the site.
    func zoom(_ step: Int) {
        let tab = browser.active
        guard !tab.isBlank else { return }
        let level = step == 0 ? 1 : Zoom.step(from: tab.zoom, by: step)
        tab.setZoom(level)
        if !isPrivate {
            Zoom.set(level, for: tab.host)
            // Other tabs of the site follow.
            for window in Session.shared.windows where !window.isPrivate {
                for other in window.browser.tabs where other.host == tab.host { other.setZoom(level) }
            }
        }
        show("\(Int((level * 100).rounded()))%", for: .seconds(1.2))
    }

    /// ⌘W. With nothing left but a start page, that is the window.
    private func closeTab() {
        if browser.isEmpty, let closeWindow { return closeWindow() }
        withAnimation(.snappy(duration: 0.22)) { browser.closeActiveTab() }
    }

    /// Brings back the tab or window closed last, the tab in its own window if that is still open.
    private func reopen() {
        switch Session.shared.takeLastClosed() {
        case .tab(let tab, let index, let window):
            let target = Session.shared.windows.first { $0.browser.id == window } ?? self
            target.browser.reopen(tab, at: index)
        case .window(let saved):
            if let open = Self.openWindow {
                open(AppModel(restoring: saved), saved)
            } else {
                for tab in saved.tabs { browser.reopen(tab, at: .max) }
            }
        case nil: break
        }
    }

    func moveToWindow(_ tab: Tab) {
        guard let open = Self.openWindow, let tab = browser.release(tab) else { return }
        open(AppModel(isPrivate: isPrivate, adopting: tab), nil)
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
            browser.active.answer(question, .dismissed)
        } else if bar.isOpen {
            bar.close()
        } else if find.isOpen {
            find.close()
        } else if library != nil {
            library = nil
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
