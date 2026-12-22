import SwiftUI
import WebKit

/// Answers WebKit's questions about one tab: where links go, what is a download, and what a
/// page may ask of the person.
final class PageDelegate: NSObject {
    weak var tab: Tab?
    private var lastCrash: Date?
    /// Sites allowed or refused the camera and microphone, until Brauser quits.
    private static var captureAnswers: [String: Bool] = [:]

    /// A file WebKit can't show (a zip), or one the site says is for saving. An error answer is
    /// never a file.
    static func isDownload(_ response: URLResponse, canShow: Bool) -> Bool {
        let http = response as? HTTPURLResponse
        if let status = http?.statusCode, status >= 400 { return false }
        if !canShow { return true }
        let disposition = http?.value(forHTTPHeaderField: "Content-Disposition") ?? ""
        return disposition.trimmingCharacters(in: .whitespaces).lowercased().hasPrefix("attachment")
    }

    /// Addresses WebKit opens itself; anything else belongs to another app.
    static func isPage(_ url: URL) -> Bool {
        ["http", "https", "about", "blob", "data", "file", "javascript"].contains(url.scheme?.lowercased() ?? "")
    }

    private static func site(_ frame: WKFrameInfo) -> String {
        let host = frame.securityOrigin.host
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }
}

// MARK: - Going places

extension PageDelegate: WKNavigationDelegate {
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let url = action.request.url else { return .allow }
        if !Self.isPage(url) {
            // An advert in a frame can't pop up another app by itself.
            if action.targetFrame?.isMainFrame != false || action.navigationType == .linkActivated {
                let site = Self.site(action.sourceFrame)
                Task { await openElsewhere(url, site: site, clicked: action.navigationType == .linkActivated) }
            }
            return .cancel
        }
        if action.shouldPerformDownload { return .download }
        #if os(macOS)
        // ⌘-click and the middle button open a link behind this tab; with ⇧, in front.
        let middle = action.buttonNumber == 1 << 2
        if action.navigationType == .linkActivated, action.modifierFlags.contains(.command) || middle {
            tab?.browser?.open(action.request, inFront: action.modifierFlags.contains(.shift), from: tab)
            return .cancel
        }
        #endif
        return .allow
    }

    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        Self.isDownload(response.response, canShow: response.canShowMIMEType) ? .download : .allow
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        tab?.started(navigation)
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        tab?.dismissQuestions()
        tab?.opened()
        tab?.recordVisit()
        tab?.iconURL = nil
        if let tab { tab.setZoom(tab.isPrivate ? tab.zoom : Zoom.level(for: tab.host)) }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
        tab?.failed(navigation, error)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        guard let tab else { return }
        tab.dismissQuestions()
        // Once is bad luck: load it again. Twice in a row, say so instead of going round in circles.
        if let lastCrash, Date.now.timeIntervalSince(lastCrash) < 30 {
            tab.problem = PageProblem(crashed: tab.url)
        } else {
            webView.reload()
        }
        lastCrash = .now
    }

    func webView(_ webView: WKWebView, respondTo challenge: URLAuthenticationChallenge) async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        let space = challenge.protectionSpace
        switch space.authenticationMethod {
        case NSURLAuthenticationMethodServerTrust:
            if let trust = space.serverTrust, CertificateExceptions.isAccepted(trust, host: space.host) {
                return (.useCredential, URLCredential(trust: trust))
            }
            return (.performDefaultHandling, nil)
        case NSURLAuthenticationMethodHTTPBasic, NSURLAuthenticationMethodHTTPDigest, NSURLAuthenticationMethodNTLM:
            if challenge.previousFailureCount == 0, let saved = challenge.proposedCredential, saved.hasPassword {
                return (.useCredential, saved)
            }
            guard let tab, case .login(let name, let password) = await tab.ask(.signIn(retry: challenge.previousFailureCount > 0), site: space.host)
            else { return (.cancelAuthenticationChallenge, nil) }
            return (.useCredential, URLCredential(user: name, password: password, persistence: .forSession))
        default:
            return (.performDefaultHandling, nil)
        }
    }

    // MARK: Downloads

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        adopt(download)
        tab?.browser?.closeIfOnlyADownload(tab)
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        adopt(download)
        if navigationResponse.isForMainFrame { tab?.browser?.closeIfOnlyADownload(tab) }
    }

    private func adopt(_ download: WKDownload) {
        tab?.downloads.adopt(download, isPrivate: tab?.isPrivate == true)
    }

    #if os(macOS)
    /// "Download Image" and "Download Linked File" in the page's right-click menu. WebKit has no
    /// public call for these; if it renames this one, those two menu items do nothing.
    @objc(_webView:contextMenuDidCreateDownload:)
    func webView(_ webView: WKWebView, contextMenuDidCreate download: WKDownload) {
        adopt(download)
    }
    #endif

    // MARK: Other apps

    private func openElsewhere(_ url: URL, site: String, clicked: Bool) async {
        #if os(macOS)
        guard let app = NSWorkspace.shared.urlForApplication(toOpen: url) else {
            return tab?.browser?.say("No app opens \(url.scheme ?? "these"): links") ?? ()
        }
        let name = FileManager.default.displayName(atPath: app.path(percentEncoded: false))
        // Clicking an email address is clear enough; anything else asks first.
        if !(clicked && url.scheme?.lowercased() == "mailto") {
            guard await tab?.ask(.openApp(name), site: site) == .yes else { return }
        }
        NSWorkspace.shared.open(url)
        #else
        if !(clicked && ["mailto", "tel"].contains(url.scheme?.lowercased() ?? "")) {
            guard await tab?.ask(.openApp("another app"), site: site) == .yes else { return }
        }
        if await !UIApplication.shared.open(url) { tab?.browser?.say("No app opens \(url.scheme ?? "these"): links") }
        #endif
    }
}

// MARK: - What a page asks for

extension PageDelegate: WKUIDelegate {
    /// `window.open` and links to a new window. The new tab keeps its tie to this page, which
    /// "Sign in with…" windows need.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        guard let tab, let browser = tab.browser else { return nil }
        return browser.openPopup(from: tab, configuration: configuration).webView
    }

    func webViewDidClose(_ webView: WKWebView) {
        guard let tab else { return }
        tab.browser?.close(tab)
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo) async {
        _ = await tab?.ask(.alert(message), site: Self.site(frame))
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo) async -> Bool {
        await tab?.ask(.confirm(message), site: Self.site(frame)) == .yes
    }

    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?,
                 initiatedByFrame frame: WKFrameInfo) async -> String? {
        guard case .text(let text) = await tab?.ask(.prompt(prompt, initial: defaultText ?? ""), site: Self.site(frame)) else { return nil }
        return text
    }

    func webView(_ webView: WKWebView, decideMediaCapturePermissionsFor origin: WKSecurityOrigin, initiatedBy frame: WKFrameInfo,
                 type: WKMediaCaptureType) async -> WKPermissionDecision {
        guard let tab else { return .deny }
        let camera = type != .microphone, microphone = type != .camera
        let key = "\(origin.protocol)://\(origin.host):\(origin.port) \(type.rawValue)"
        if let known = Self.captureAnswers[key] { return known ? .grant : .deny }
        let answer = await tab.ask(.capture(camera: camera, microphone: microphone), site: origin.host)
        // Leaving the page or pressing Escape isn't an answer: the site may ask again.
        if answer != .dismissed { Self.captureAnswers[key] = answer == .yes }
        return answer == .yes ? .grant : .deny
    }

    #if os(macOS)
    /// `window.print()`. WebKit has no public call for it; without this one, a page's own Print
    /// button would do nothing.
    @objc(_webView:printFrame:)
    func webView(_ webView: WKWebView, printFrame frame: NSObject) { AppModel.printPage(webView) }

    func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters, initiatedByFrame frame: WKFrameInfo) async -> [URL]? {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = parameters.allowsMultipleSelection
        panel.canChooseDirectories = parameters.allowsDirectories
        panel.canChooseFiles = true
        panel.prompt = "Choose"
        let answer = if let window = webView.window { await panel.beginSheetModal(for: window) } else { await panel.begin() }
        return answer == .OK ? panel.urls : nil
    }
    #endif
}
