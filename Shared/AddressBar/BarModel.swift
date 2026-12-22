import Foundation
import Observation
import SwiftUI

/// The address bar while it is open: what is typed, what it could mean, and which line is picked.
@Observable
final class BarModel {
    /// Where the answer opens.
    enum Destination { case thisTab, newTab }

    private(set) var isOpen = false
    private(set) var destination = Destination.thisTab
    /// What the person typed, without the part filled in behind it.
    private(set) var typed = ""
    /// Nothing typed yet: the page's address is there, all selected.
    private(set) var isUntouched = true
    private(set) var rows: [Suggestion] = []
    /// The line Return opens.
    private(set) var selected: Int?
    private(set) var completion: String?
    /// Goes up when the text in the field has to be replaced and selected as a whole.
    private(set) var opened = 0

    /// The tab that was in front when the bar opened.
    @ObservationIgnored private(set) var tabID: UUID?
    @ObservationIgnored weak var app: AppModel?
    @ObservationIgnored private var searches: (text: String, words: [String]) = ("", [])
    @ObservationIgnored private var fetching: Task<Void, Never>?
    @ObservationIgnored private var completes = true
    @ObservationIgnored private var movedByKeys = false

    /// What the field shows: the picked line's address, or what is typed with its completion.
    var display: String {
        if movedByKeys, let selected, rows.indices.contains(selected), let text = rows[selected].text { return text }
        return completion ?? typed
    }

    /// Return would open a page on this computer.
    var opensLocal: Bool {
        guard isOpen, let selected, rows.indices.contains(selected), case .page(let url) = rows[selected].target else { return false }
        return Address.isLocal(url)
    }

    // MARK: Opening and closing

    func open(_ destination: Destination = .thisTab) {
        guard let app else { return }
        let tab = app.browser.active
        app.find.close()
        app.library = nil
        tabID = tab.id
        self.destination = tab.isBlank ? .thisTab : destination
        typed = destination == .newTab || tab.isBlank ? "" : tab.address?.absoluteString ?? ""
        isUntouched = true
        completion = nil
        selected = nil
        movedByKeys = false
        rows = typed.isEmpty ? start : []
        isOpen = true
        opened += 1
    }

    /// The sites used most. The start page shows them already.
    private var start: [Suggestion] {
        guard let app, !app.isPrivate, !app.browser.active.isBlank else { return [] }
        return Suggestions.start(topSites: History.shared.topSites(6))
    }

    func close() {
        guard isOpen else { return }
        fetching?.cancel()
        isOpen = false
        typed = ""
        rows = []
        completion = nil
        selected = nil
    }

    // MARK: Typing

    func type(_ text: String, deleting: Bool = false) {
        typed = text
        isUntouched = false
        completes = !deleting
        movedByKeys = false
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            fetching?.cancel()
            completion = nil
            rows = start
            selected = nil
            return
        }
        suggest()
        fetchSearches(for: text)
    }

    private func suggest() {
        guard let app else { return }
        let result = Suggestions.make(for: typed, from: app.suggestionSources(searches: usableSearches), engine: .current, completes: completes)
        completion = result.completion
        rows = result.rows
        selected = rows.isEmpty ? nil : 0
    }

    /// Suggestions for a shorter text still help while the new ones are on their way, and keep
    /// the list from jumping with every letter.
    private var usableSearches: [String] {
        guard !searches.text.isEmpty else { return [] }
        let text = typed.lowercased()
        if searches.text == typed { return searches.words }
        return searches.words.filter { $0.lowercased().hasPrefix(text) }
    }

    private func fetchSearches(for text: String) {
        fetching?.cancel()
        guard SearchSuggestions.isOn, app?.isPrivate != true, SearchSuggestions.isSearch(text) else { return }
        fetching = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled else { return }
            let words = await SearchSuggestions.fetch(text, from: .current)
            guard let self, !Task.isCancelled, self.isOpen, self.typed == text else { return }
            self.searches = (text, words)
            // Not while someone is walking through the list: it would move under them.
            if !self.movedByKeys { self.suggest() }
        }
    }

    // MARK: Choosing

    func move(by step: Int) {
        guard !rows.isEmpty else { return }
        let next = (selected ?? (step > 0 ? -1 : rows.count)) + step
        selected = (next + rows.count) % rows.count
        movedByKeys = true
    }

    /// Return: open the picked line, or load the page again when nothing changed.
    func submit(inNewTab: Bool = false) {
        guard let app else { return }
        if inNewTab { destination = .newTab }
        if let selected, rows.indices.contains(selected) {
            choose(rows[selected])
        } else if isUntouched, !typed.isEmpty {
            close()
            app.browser.active.reload()
        } else {
            close()
        }
    }

    func choose(_ row: Suggestion, inNewTab: Bool = false) {
        guard let app else { return }
        let destination = inNewTab ? .newTab : destination
        close()
        switch row.target {
        case .page(let url): app.go(to: url, destination)
        case .search(let text): app.go(to: SearchEngine.current.url(for: text), destination)
        case .tab(let id): app.show(tab: id)
        case .action(let action): app.perform(action)
        }
    }
}
