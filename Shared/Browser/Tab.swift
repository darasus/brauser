import Observation
import SwiftUI
import WebKit

/// One tab: a WebKit page and everything the rest of the app shows about it.
///
/// WebKit's own state (address, title, progress) is copied here as it changes, so views can
/// simply read it. A tab without a page yet shows the start page.
@Observable
final class Tab: Identifiable {
    let id = UUID()
    /// The page, once there is one to show.
    private(set) var webView: PageWebView?

    /// Where the page is, or where it is going.
    private(set) var url: URL?
    private(set) var title = ""
    private(set) var isLoading = false
    private(set) var progress = 0.0
    private(set) var canGoBack = false
    private(set) var canGoForward = false
    /// Everything on the page came over an encrypted connection.
    private(set) var isSecure = false
    /// The site's colour for the space around it, when it names one.
    private(set) var themeColor: Color?

    /// The site's icon, for the list of tabs.
    var iconURL: URL? {
        didSet { if let iconURL, let recorded { History.shared.describe(recorded, icon: iconURL) } }
    }
    /// The page's colour at the bottom of what's showing (the fade under the bar takes it).
    var bottomColor: PageColor?
    /// Scrolled down to read: the bar shrinks out of the way.
    var isScrolledDown = false

    /// Why there is no page to show, such as no internet connection.
    var problem: PageProblem?
    /// What the page is waiting for an answer to; the first one is on screen.
    private(set) var questions: [PageQuestion] = []

    /// The password manager's state for this tab.
    let autofill = PageAutofill()
    @ObservationIgnored weak var browser: BrowserModel?
    /// The tab whose page opened this one. Closing this one goes back there.
    @ObservationIgnored weak var opener: Tab?
    @ObservationIgnored let downloads: Downloads
    @ObservationIgnored private let delegate = PageDelegate()
    /// The address last written to the history; the same one twice in a row is a reload.
    @ObservationIgnored private var recorded: URL?
    /// The next page was asked for by name, in the bar.
    @ObservationIgnored private var wasTyped = false
    @ObservationIgnored private var watching: [NSKeyValueObservation] = []

    init(browser: BrowserModel? = nil, downloads: Downloads = .shared) {
        self.browser = browser
        self.downloads = downloads
        autofill.tab = self
        delegate.tab = self
    }

    /// Makes the page if there isn't one. A window a site opens has to be made with the
    /// configuration WebKit hands over, or the two pages can't talk to each other.
    @discardableResult
    func makePage(configuration: WKWebViewConfiguration? = nil) -> PageWebView {
        if let webView { return webView }
        let view = PageWebView(frame: CGRect(x: 0, y: 0, width: 1000, height: 700),
                               configuration: configuration ?? PageSetup.configuration())
        view.tab = self
        view.navigationDelegate = delegate
        view.uiDelegate = delegate
        view.allowsBackForwardNavigationGestures = true
        view.allowsLinkPreview = true
        #if os(macOS)
        view.allowsMagnification = true
        #endif
        webView = view
        watch(view)
        return view
    }

    private func watch(_ view: PageWebView) {
        func follow<Value>(_ keyPath: KeyPath<PageWebView, Value>, _ update: @escaping @MainActor (Tab, PageWebView) -> Void) {
            // WebKit changes these on the main thread.
            watching.append(view.observe(keyPath) { [weak self] view, _ in
                MainActor.assumeIsolated { if let self { update(self, view) } }
            })
        }
        follow(\.url) { tab, view in
            if tab.url != view.url { tab.url = view.url }
            // A page that changes its address without loading (most web apps) is a visit too.
            if !view.isLoading { tab.recordVisit() }
        }
        follow(\.title) { tab, view in
            tab.title = view.title ?? ""
            if let url = tab.recorded, url == view.url { History.shared.describe(url, title: tab.title) }
        }
        follow(\.isLoading) { tab, view in tab.isLoading = view.isLoading }
        follow(\.estimatedProgress) { tab, view in tab.progress = view.estimatedProgress }
        follow(\.canGoBack) { tab, view in tab.canGoBack = view.canGoBack }
        follow(\.canGoForward) { tab, view in tab.canGoForward = view.canGoForward }
        follow(\.hasOnlySecureContent) { tab, view in tab.isSecure = view.hasOnlySecureContent }
        follow(\.themeColor) { tab, view in tab.themeColor = view.themeColor.map { Color($0) } }
    }

    // MARK: What it shows

    /// Nothing opened yet: the start page is showing.
    var isBlank: Bool {
        problem == nil && opener == nil && (address == nil || address?.absoluteString == "about:blank")
    }

    /// The address to show: the one that failed, when one did.
    var address: URL? { problem?.url ?? url }

    var displayTitle: String {
        if isBlank { return "New Tab" }
        if problem == nil, !title.isEmpty { return title }
        return host.isEmpty ? (address?.lastPathComponent ?? "Loading…") : host
    }

    /// The site's name without "www."
    var host: String {
        guard let host = address?.host(percentEncoded: false) else { return "" }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    // MARK: Going places

    func load(_ url: URL, typed: Bool = false) {
        wasTyped = typed
        load(URLRequest(url: url))
    }

    func load(_ request: URLRequest) {
        problem = nil
        url = request.url
        makePage().load(request)
    }

    func goBack() {
        // A page that failed to open was never left: closing the message is going back.
        if let problem, problem.replacedPage {
            self.problem = nil
            return
        }
        problem = nil
        webView?.goBack()
    }

    func goForward() {
        problem = nil
        webView?.goForward()
    }

    func reload(ignoringCache: Bool = false) {
        if let failed = problem {
            if case .crashed = failed.kind { problem = nil; webView?.reload() } else if let url = failed.url { load(url) }
            return
        }
        if ignoringCache { webView?.reloadFromOrigin() } else { webView?.reload() }
    }

    func stop() { webView?.stopLoading() }

    /// Writes the page on screen to the history.
    func recordVisit() {
        guard let url = webView?.url, url != recorded else { return }
        recorded = url
        History.shared.visit(url, typed: wasTyped)
        wasTyped = false
    }

    // MARK: Scripts

    /// Runs the body of a JavaScript function on the page. It may `await`.
    @discardableResult
    func run(_ script: String, _ arguments: [String: Any] = [:], in world: WKContentWorld = PageSetup.world) async throws -> Any? {
        try await webView?.callAsyncJavaScript(script, arguments: arguments, in: nil, contentWorld: world)
    }

    // MARK: Questions

    /// Puts a question from the page on screen and waits for the answer.
    func ask(_ kind: PageQuestion.Kind, site: String) async -> PageQuestion.Answer {
        await withCheckedContinuation { continuation in
            questions.append(PageQuestion(kind: kind, site: site) { continuation.resume(returning: $0) })
        }
    }

    func answer(_ question: PageQuestion, _ answer: PageQuestion.Answer) {
        guard let index = questions.firstIndex(where: { $0.id == question.id }) else { return }
        questions.remove(at: index).reply(answer)
    }

    /// WebKit insists on an answer to every question, also when the page is going away.
    func dismissQuestions() {
        let open = questions
        questions = []
        for question in open { question.reply(.no) }
    }

    /// The tab is closing: stop everything the page is doing.
    func close() {
        dismissQuestions()
        autofill.closed()
        watching = []
        guard let view = webView else { return }
        view.stopLoading()
        view.navigationDelegate = nil
        view.uiDelegate = nil
        view.removeFromSuperview()
        webView = nil
    }
}
