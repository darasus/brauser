import SwiftUI

enum LibrarySection: String, CaseIterable, Identifiable {
    case history, bookmarks
    var id: String { rawValue }
    var title: String { self == .history ? "History" : "Bookmarks" }
}

/// The pages visited and the pages kept, with one search field for both.
struct LibraryView: View {
    let model: AppModel
    @Binding var section: LibrarySection
    var close: () -> Void

    @State private var search = ""
    @FocusState private var searching: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Picker("", selection: $section) {
                    ForEach(LibrarySection.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                HStack(spacing: 7) {
                    Image(systemName: "magnifyingglass").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                    TextField("Search \(section.title)", text: $search)
                        .textFieldStyle(.plain)
                        .focused($searching)
                        .autocorrectionDisabled()
                }
                .padding(.horizontal, 11)
                .frame(height: 30)
                .background(.primary.opacity(0.07), in: .capsule)
                if section == .history {
                    Button("Clear…") {
                        close()
                        model.perform(.clearData)
                    }
                    .fixedSize()
                }
                #if os(macOS)
                Button("Close", systemImage: "xmark", action: close)
                    .labelStyle(.iconOnly)
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .help("Close")
                #endif
            }
            .padding(14)
            Divider()
            switch section {
            case .history: HistoryList(model: model, search: search, close: close)
            case .bookmarks: BookmarkList(model: model, search: search, close: close)
            }
        }
        #if os(macOS)
        .onAppear { searching = true }
        #endif
    }
}

/// Opens in this tab; with ⌘ held, in a new one.
private func open(_ url: URL, in model: AppModel, close: () -> Void) {
    #if os(macOS)
    let newTab = NSEvent.modifierFlags.contains(.command)
    #else
    let newTab = false
    #endif
    close()
    model.open(url, inNewTab: newTab)
}

private struct HistoryList: View {
    let model: AppModel
    let search: String
    let close: () -> Void
    @State private var visits: [History.Visit] = []
    @State private var hasMore = true
    private static let step = 150

    var body: some View {
        Group {
            if visits.isEmpty {
                ContentUnavailableView(search.isEmpty ? "No History Yet" : "Nothing Found", systemImage: "clock",
                                       description: Text(search.isEmpty ? "Pages you visit are listed here for a year." : "No visited page has these words."))
                    .frame(maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 1, pinnedViews: []) {
                        ForEach(days, id: \.day) { group in
                            Text(Self.name(of: group.day))
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 12)
                                .padding(.top, 14)
                                .padding(.bottom, 4)
                            ForEach(group.visits) { visit in
                                LibraryRow(icon: visit.icon, title: visit.title.isEmpty ? Address.short(visit.url) : visit.title,
                                           detail: Address.short(visit.url), note: visit.date.formatted(date: .omitted, time: .shortened)) {
                                    open(visit.url, in: model, close: close)
                                } remove: {
                                    History.shared.remove(visit)
                                }
                                .contextMenu {
                                    Button("Open in New Tab") { close(); model.open(visit.url, inNewTab: true) }
                                    Button("Copy Link") { Clipboard.copy(visit.url.absoluteString) }
                                    Divider()
                                    Button("Remove from History") { History.shared.remove(visit) }
                                }
                                .onAppear { if visit.id == visits.last?.id { more() } }
                            }
                        }
                    }
                    .padding(8)
                }
            }
        }
        .task(id: Key(search: search, version: History.shared.version)) { load() }
    }

    private struct Key: Equatable { var search: String; var version: Int }

    private var days: [(day: Date, visits: [History.Visit])] {
        var groups: [(day: Date, visits: [History.Visit])] = []
        for visit in visits {
            let day = Calendar.current.startOfDay(for: visit.date)
            if groups.last?.day == day { groups[groups.count - 1].visits.append(visit) } else { groups.append((day, [visit])) }
        }
        return groups
    }

    private static func name(of day: Date) -> String {
        if Calendar.current.isDateInToday(day) { return "Today" }
        if Calendar.current.isDateInYesterday(day) { return "Yesterday" }
        return day.formatted(.dateTime.weekday(.wide).day().month(.wide).year())
    }

    private func load() {
        visits = History.shared.visits(matching: search, limit: max(Self.step, visits.count))
        hasMore = true
    }

    private func more() {
        guard hasMore, let last = visits.last else { return }
        let next = History.shared.visits(matching: search, before: last.date, limit: Self.step)
        hasMore = next.count == Self.step
        visits += next
    }
}

private struct BookmarkList: View {
    let model: AppModel
    let search: String
    let close: () -> Void
    @State private var editing: Bookmark?

    var body: some View {
        let bookmarks = Bookmarks.shared
        let words = search.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        let found = bookmarks.items.filter { words.isEmpty || Suggestions.matches(words, $0.title, Address.short($0.url)) > 0 }
        Group {
            if found.isEmpty {
                ContentUnavailableView(search.isEmpty ? "No Bookmarks Yet" : "Nothing Found", systemImage: "bookmark",
                                       description: Text(search.isEmpty ? "Keep the page you are on with Bookmark This Page." : "No bookmark has these words."))
                    .frame(maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 1) {
                        ForEach(found.filter { $0.folder.isEmpty }.reversed()) { row($0) }
                        ForEach(bookmarks.folders, id: \.self) { folder in
                            let inside = found.filter { $0.folder == folder }
                            if !inside.isEmpty {
                                Label(folder, systemImage: "folder")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 12)
                                    .padding(.top, 14)
                                    .padding(.bottom, 4)
                                ForEach(inside) { row($0) }
                            }
                        }
                    }
                    .padding(8)
                }
            }
        }
        .sheet(item: $editing) { BookmarkEditor(bookmark: $0) }
    }

    private func row(_ bookmark: Bookmark) -> some View {
        LibraryRow(icon: History.shared.pages[bookmark.url.absoluteString]?.icon, fallback: "bookmark",
                   title: bookmark.title, detail: Address.short(bookmark.url)) {
            open(bookmark.url, in: model, close: close)
        } remove: {
            Bookmarks.shared.remove(bookmark)
        }
        .contextMenu {
            Button("Open in New Tab") { close(); model.open(bookmark.url, inNewTab: true) }
            Button("Copy Link") { Clipboard.copy(bookmark.url.absoluteString) }
            Divider()
            Button("Edit…") { editing = bookmark }
            Button("Delete Bookmark") { Bookmarks.shared.remove(bookmark) }
        }
    }
}

private struct BookmarkEditor: View {
    @State var bookmark: Bookmark
    @State private var address = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let url = Address.url(typed: address)
        VStack(alignment: .leading, spacing: 16) {
            Text("Edit Bookmark").font(.headline)
            Form {
                TextField("Name", text: $bookmark.title)
                TextField("Address", text: $address).autocorrectionDisabled()
                TextField("Folder", text: $bookmark.folder, prompt: Text("None"))
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") {
                    if let url { bookmark.url = url }
                    bookmark.folder = bookmark.folder.trimmingCharacters(in: .whitespaces)
                    Bookmarks.shared.update(bookmark)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(url == nil || bookmark.title.isEmpty)
            }
        }
        .padding(20)
        #if os(macOS)
        .frame(width: 420)
        #endif
        .onAppear { address = bookmark.url.absoluteString }
    }
}

private struct LibraryRow: View {
    let icon: URL?
    var fallback = "globe"
    let title: String
    let detail: String
    var note = ""
    let action: () -> Void
    let remove: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 11) {
                SiteIcon(url: icon, fallback: fallback).frame(width: 18, height: 18)
                Text(title).font(.system(size: 14, weight: .medium)).lineLimit(1).layoutPriority(1)
                Text(detail).font(.system(size: 13)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
                if !hovered { Text(note).font(.system(size: 12).monospacedDigit()).foregroundStyle(.secondary).fixedSize() }
            }
            .padding(.leading, 12)
            .padding(.trailing, hovered ? 36 : 12)
            #if os(macOS)
            .frame(height: 34)
            #else
            .frame(height: 46)
            #endif
            .contentShape(.rect)
            .background(.primary.opacity(hovered ? 0.07 : 0), in: .rect(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain)
        .focusable(false)
        .overlay(alignment: .trailing) {
            if hovered {
                Button("Remove", systemImage: "xmark", action: remove)
                    .labelStyle(.iconOnly)
                    .buttonStyle(.plain)
                    .font(.system(size: 10, weight: .bold))
                    .frame(width: 24, height: 24)
                    .contentShape(.circle)
                    .padding(.trailing, 7)
                    .help("Remove")
            }
        }
        .onHover { hovered = $0 }
        .accessibilityAction(named: "Remove", remove)
    }
}
