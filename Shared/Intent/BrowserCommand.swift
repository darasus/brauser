import Foundation

/// How far a scroll command moves the page.
enum ScrollAmount: Equatable, Sendable {
    case small, page, large

    /// Fraction of the viewport height to scroll.
    var viewportFraction: Double {
        switch self {
        case .small: 0.35
        case .page: 0.8
        case .large: 2.0
        }
    }
}

/// Everything Brauser can do, as one flat list. Both the fast matcher and the
/// on-device model produce one of these; `CommandRunner` executes it.
enum BrowserCommand: Equatable, Sendable {
    // Navigation
    case open(String)
    case search(query: String, site: String?)
    case back, forward, reload, stop, home

    // Scrolling
    case scroll(up: Bool, amount: ScrollAmount)
    case scrollToTop, scrollToBottom
    case scrollTo(String)

    // Page control
    case click(String)
    case clickNumber(Int)
    case clickElement(Int)
    case type(text: String, field: String?)
    case submit
    case find(String)
    case zoomIn, zoomOut, zoomReset
    case showLabels, hideLabels
    case playPause

    // Reading
    case summarize, readAloud, stopReading

    // Tabs
    case newTab(String?)
    case closeTab, nextTab, previousTab
    case switchTab(String)

    // Files
    case showDownloads, downloadPage

    // App
    case toggleFullScreen
    case help
    case confirm, cancel
}
