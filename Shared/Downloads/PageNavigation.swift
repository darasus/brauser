import Foundation
import WebKit

/// Decides what happens to each navigation in a tab: show it, or download it.
final class PageNavigation: WebPage.NavigationDeciding {
    weak var tab: Tab?

    func decidePolicy(for action: WebPage.NavigationAction, preferences: inout WebPage.NavigationPreferences) async -> WKNavigationActionPolicy {
        // Every navigation comes by here first, so the tab is ready before one becomes a download.
        tab?.catchDownloads()
        return action.shouldPerformDownload ? .download : .allow
    }

    func decidePolicy(for response: WebPage.NavigationResponse) async -> WKNavigationResponsePolicy {
        Self.isDownload(response.response, canShow: response.canShowMimeType) ? .download : .allow
    }

    /// A file WebKit can't show (a zip), or one the site says is for saving. An error answer is
    /// never a file.
    static func isDownload(_ response: URLResponse, canShow: Bool) -> Bool {
        let http = response as? HTTPURLResponse
        if let status = http?.statusCode, status >= 400 { return false }
        if !canShow { return true }
        let disposition = http?.value(forHTTPHeaderField: "Content-Disposition") ?? ""
        return disposition.trimmingCharacters(in: .whitespaces).lowercased().hasPrefix("attachment")
    }
}

/// Stands in front of `WebPage`'s own navigation delegate and receives downloads.
///
/// `WebPage` lets an app answer "download this", but has no way to hand over the download
/// that follows: its delegate leaves that call out, and WebKit then drops the file. This passes
/// every call on to that delegate and answers only the ones about downloads itself.
final class DownloadCatcher: NSObject, WKNavigationDelegate {
    private nonisolated(unsafe) let original: NSObject
    private let downloads: Downloads

    init(original: NSObject, downloads: Downloads) {
        self.original = original
        self.downloads = downloads
    }

    nonisolated override func responds(to selector: Selector!) -> Bool {
        super.responds(to: selector) || original.responds(to: selector)
    }

    nonisolated override func forwardingTarget(for selector: Selector!) -> Any? {
        original.responds(to: selector) ? original : super.forwardingTarget(for: selector)
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        downloads.adopt(download)
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        downloads.adopt(download)
    }

    #if os(macOS)
    /// "Download Image" and "Download Linked File" in the page's right-click menu. WebKit has no
    /// public call for these; if it renames this one, those two menu items do nothing.
    @objc(_webView:contextMenuDidCreateDownload:)
    func webView(_ webView: WKWebView, contextMenuDidCreate download: WKDownload) {
        downloads.adopt(download)
    }
    #endif
}
