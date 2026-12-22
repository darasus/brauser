import Foundation
import Observation
import WebKit

/// Looking for words on the page, in the bar.
@Observable
final class PageFind {
    private(set) var isOpen = false
    private(set) var text = ""
    private(set) var count = 0
    /// Which match is marked, from 1.
    private(set) var index = 0
    /// Goes up each time the field should take the keyboard.
    private(set) var opened = 0

    @ObservationIgnored weak var app: AppModel?
    @ObservationIgnored private weak var tab: Tab?
    @ObservationIgnored private var searching: Task<Void, Never>?
    private static let source = PageSetup.resource("Find")

    var result: String {
        if text.isEmpty { return "" }
        return count == 0 ? "Not found" : "\(index) of \(count == 2000 ? "2000+" : String(count))"
    }

    func open() {
        guard let app, !app.browser.active.isBlank, app.browser.active.problem == nil else { return }
        app.bar.close()
        app.card = nil
        #if os(iOS)
        app.browser.active.webView?.findInteraction?.presentFindNavigator(showingReplace: false)
        #else
        tab = app.browser.active
        isOpen = true
        opened += 1
        // The words of last time are still there.
        if !text.isEmpty { search(text) }
        #endif
    }

    func close() {
        guard isOpen else { return }
        isOpen = false
        count = 0
        index = 0
        searching?.cancel()
        if let tab { Task { try? await Self.call("clear()", on: tab) } }
        #if os(macOS)
        if let page = tab?.webView { page.window?.makeFirstResponder(page) }
        #endif
        tab = nil
    }

    func search(_ text: String) {
        self.text = text
        run("search(text)")
    }

    func next() { step(1) }
    func previous() { step(-1) }

    private func step(_ by: Int) {
        guard isOpen else { return open() }
        run("step(\(by))")
    }

    private func run(_ call: String) {
        guard let tab else { return }
        searching?.cancel()
        let text = text
        searching = Task { [weak self] in
            let answer = try? await Self.call(call, on: tab, text: text)
            guard let self, !Task.isCancelled, self.isOpen else { return }
            count = answer?.count ?? 0
            index = answer?.index ?? 0
        }
    }

    @discardableResult
    static func call(_ call: String, on tab: Tab, text: String = "") async throws -> (count: Int, index: Int) {
        let answer = try await tab.run("\(source)\nreturn window.__brauserFind.\(call);", ["text": text]) as? [String: Any]
        return ((answer?["count"] as? NSNumber)?.intValue ?? 0, (answer?["index"] as? NSNumber)?.intValue ?? 0)
    }
}
