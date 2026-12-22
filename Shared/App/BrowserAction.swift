import Foundation

/// Everything the bar can do besides opening pages. The menus use these too, so a name and a
/// shortcut are written once.
enum BrowserAction: String, CaseIterable {
    case newTab, closeTab, reopenTab, toggleTabs
    case reload, copyLink, addBookmark
    case downloads

    var title: String {
        switch self {
        case .newTab: "New Tab"
        case .closeTab: "Close Tab"
        case .reopenTab: "Reopen Closed Tab"
        case .toggleTabs: "Show or Hide Tabs"
        case .reload: "Reload"
        case .copyLink: "Copy Link"
        case .addBookmark: "Bookmark This Page"
        case .downloads: "Downloads"
        }
    }

    var icon: String {
        switch self {
        case .newTab: "plus"
        case .closeTab: "xmark"
        case .reopenTab: "arrow.uturn.backward"
        case .toggleTabs: "sidebar.left"
        case .reload: "arrow.clockwise"
        case .copyLink: "link"
        case .addBookmark: "bookmark"
        case .downloads: "arrow.down.circle"
        }
    }

    /// The keys that do the same, to learn from the list.
    var shortcut: String {
        #if os(macOS)
        switch self {
        case .newTab: "⌘T"
        case .closeTab: "⌘W"
        case .reopenTab: "⇧⌘T"
        case .toggleTabs: "⌘S"
        case .reload: "⌘R"
        case .copyLink: "⇧⌘C"
        case .addBookmark: "⌘D"
        case .downloads: "⌥⌘L"
        }
        #else
        ""
        #endif
    }

    /// Other words people use for it.
    private var alsoCalled: String {
        switch self {
        case .toggleTabs: "sidebar list"
        case .reload: "refresh"
        case .copyLink: "url address"
        case .addBookmark: "save favourite favorite"
        case .downloads: "files"
        default: ""
        }
    }

    /// Every word starts a word of its name, and at least three letters were typed.
    func matches(_ words: [String]) -> Bool {
        guard words.joined().count >= 3 else { return false }
        let names = (title + " " + alsoCalled).lowercased().split(separator: " ")
        return words.allSatisfy { word in names.contains { $0.hasPrefix(word) } }
    }
}
