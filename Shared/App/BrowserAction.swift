import Foundation

/// Everything the bar can do besides opening pages. The menus use these too, so a name and a
/// shortcut are written once.
enum BrowserAction: String, CaseIterable {
    case newTab, closeTab, reopenTab, pinTab, moveTabToWindow, toggleTabs
    case newWindow, newPrivateWindow
    case reload, copyLink, addBookmark
    case history, bookmarks, downloads

    var title: String {
        switch self {
        case .newTab: "New Tab"
        case .closeTab: "Close Tab"
        case .reopenTab: "Reopen Closed Tab"
        case .pinTab: "Pin Tab"
        case .moveTabToWindow: "Move Tab to New Window"
        case .toggleTabs: "Show or Hide Tabs"
        case .newWindow: "New Window"
        case .newPrivateWindow: "New Private Window"
        case .history: "History"
        case .bookmarks: "Bookmarks"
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
        case .pinTab: "pin"
        case .moveTabToWindow: "macwindow.badge.plus"
        case .toggleTabs: "sidebar.left"
        case .newWindow: "macwindow"
        case .newPrivateWindow: "eyeglasses"
        case .history: "clock"
        case .bookmarks: "book"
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
        case .pinTab, .moveTabToWindow: ""
        case .toggleTabs: "⌘S"
        case .newWindow: "⌘N"
        case .newPrivateWindow: "⇧⌘N"
        case .history: "⌘Y"
        case .bookmarks: "⌥⌘B"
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
        case .newPrivateWindow: "incognito"
        case .history: "visited recent"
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
