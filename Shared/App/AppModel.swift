import Foundation
import Observation
import SwiftUI

/// A glass card shown above the address bar.
enum Card: Equatable {
    case downloads
}

/// One window: its tabs, and what the address bar is doing.
@Observable
final class AppModel {
    enum Phase: Equatable {
        case idle, typing
    }

    let browser = BrowserModel()

    var phase: Phase = .idle
    var typedText = ""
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

    init() {
        LeftoverAPIKey.delete()
        Autofill.shared.onStatus = { [weak self] text in self?.show(text, for: .seconds(3)) }
        browser.onStatus = { [weak self] text in self?.show(text, for: .seconds(3)) }
    }

    // MARK: The address bar

    func beginTyping() {
        phase = .typing
    }

    func endTyping() {
        typedText = ""
        if phase == .typing { phase = .idle }
    }

    func submitTyped() {
        let text = typedText
        endTyping()
        go(text)
    }

    /// Opens an address, or searches for anything that isn't one.
    func go(_ text: String) {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        browser.load(Address.url(typed: text) ?? SearchEngine.current.url(for: text))
    }

    /// Escape: close whatever is open above the bar.
    func cancel() {
        Autofill.shared.cancel()
        if let question = browser.active.questions.first { browser.active.answer(question, .no) }
        card = nil
        endTyping()
    }

    // MARK: Tabs

    /// A fresh tab, with the cursor in the bar ready for where to go.
    func newTab() {
        browser.newTab()
        typedText = ""
        beginTyping()
    }

    /// Sets the list's width while its edge is dragged; `save` once the drag ends.
    func resizeTabs(to width: CGFloat, save: Bool = false) {
        tabsWidth = min(max(width, TabsList.widths.lowerBound), TabsList.widths.upperBound)
        if save { UserDefaults.standard.set(Double(tabsWidth), forKey: "tabsWidth") }
    }

    func toggleTabs() {
        endTyping()
        withAnimation(.snappy(duration: 0.26)) { showsTabs.toggle() }
        UserDefaults.standard.set(showsTabs, forKey: "showsTabs")
    }

    // MARK: Page actions

    func copyLink() {
        guard let url = browser.active.address else { return }
        Clipboard.copy(url.absoluteString)
        endTyping()
        show("Link copied")
    }

    func showDownloads() {
        endTyping()
        card = .downloads
    }

    func dismissCard() { card = nil }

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
