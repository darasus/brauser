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

    /// Where the page on screen is, or where the person asked to go. Never where a page wants to
    /// go by itself: until that opens, the old page is still there, under a name that isn't its own.
    private(set) var url: URL?
    /// Goes up with every page that opens in this tab.
    private(set) var loads = 0
    private(set) var title = ""
    private(set) var isLoading = false
    private(set) var progress = 0.0
    private(set) var canGoBack = false
    private(set) var canGoForward = false
    /// Everything on the page came over an encrypted connection, from who it says it is.
    private(set) var isSecure = false
    /// The person opened this site although its certificate can't be trusted.
    private(set) var hasBadCertificate = false
    /// The site's colour for the space around it, when it names one.
    private(set) var themeColor: Color?

    /// The site's icon, for the list of tabs.
    var iconURL: URL? {
        didSet {
            guard let iconURL else { return }
            if !isPrivate, let recorded { History.shared.describe(recorded, icon: iconURL) }
            // A pinned tab can be on another site for a while; the pin keeps its own icon.
            if let pin, let host = webView?.url?.host() { Pins.shared.describe(pin, icon: iconURL, from: host) }
        }
    }
    /// The page's colour at the bottom of what's showing (the fade under the bar takes it).
    var bottomColor: PageColor?
    #if os(iOS)
    /// What goes behind the clock: the colour the site names, or else the page's own.
    private(set) var topColor: PageColor?
    #endif
    /// Where the link under the pointer goes.
    var link: String?
    /// Scrolled down to read: the bar shrinks out of the way.
    var isScrolledDown = false

    /// Why there is no page to show, such as no internet connection.
    var problem: PageProblem?
    /// What the page is waiting for an answer to; the first one is on screen.
    private(set) var questions: [PageQuestion] = []

    /// The page makes sound now.
    private(set) var isPlayingSound = false
    private(set) var isMuted = false
    /// Which pinned site this tab is, if it is one.
    var pin: UUID?

    /// The password manager's state for this tab.
    let autofill = PageAutofill()
    @ObservationIgnored weak var browser: BrowserModel?
    /// The tab whose page opened this one. Closing this one goes back there.
    @ObservationIgnored weak var opener: Tab?
    @ObservationIgnored let downloads: Downloads
    @ObservationIgnored private let delegate = PageDelegate()
    /// What to open once the tab is shown: tabs from last time have no page until then.
    @ObservationIgnored private var asleep: SavedTab?
    @ObservationIgnored var lastShown = Date.distantPast
    @ObservationIgnored private var soundWatch: NSObject?
    /// The address last written to the history; the same one twice in a row is a reload.
    @ObservationIgnored private var recorded: URL?
    /// The next page was asked for by name, in the bar.
    @ObservationIgnored private var wasTyped = false
    @ObservationIgnored private var watching: [NSKeyValueObservation] = []
    /// The address of the page on screen.
    @ObservationIgnored private var committed: URL?
    /// The load the person asked for, until it opens or fails.
    @ObservationIgnored private var asked: WKNavigation?
    /// Opened by a page, which can write into it before it has an address.
    @ObservationIgnored private var isPopup = false

    init(browser: BrowserModel? = nil, downloads: Downloads = .shared) {
        self.browser = browser
        self.downloads = downloads
        autofill.tab = self
        delegate.tab = self
    }

    convenience init(browser: BrowserModel?, saved: SavedTab) {
        self.init(browser: browser)
        rest(as: saved)
    }

    convenience init(browser: BrowserModel?, pin: Pin) {
        self.init(browser: browser, saved: SavedTab(url: pin.url, title: pin.title, icon: pin.icon))
        self.pin = pin.id
    }

    var isPrivate: Bool { browser?.isPrivate ?? false }

    // MARK: Asleep

    /// In the list, but without a page: it takes no memory and loads when it is shown.
    var isAsleep: Bool { asleep != nil }

    private func rest(as saved: SavedTab) {
        asleep = saved
        url = saved.url
        title = saved.title
        iconURL = saved.icon
    }

    func sleep(as saved: SavedTab) {
        close()
        problem = nil
        isLoading = false
        canGoBack = false
        canGoForward = false
        isScrolledDown = false
        recorded = nil
        rest(as: saved)
    }

    func wake() {
        guard let saved = asleep else { return }
        asleep = nil
        // Coming back to a page isn't visiting it.
        recorded = saved.url
        let view = makePage()
        if let state = saved.state { view.interactionState = state }
        if view.url == nil { load(saved.url) }
    }

    /// What to keep of this tab; nothing for an empty one.
    var saved: SavedTab? {
        if let asleep { return asleep }
        guard !isBlank, let address, History.isWorthKeeping(address) else { return nil }
        return SavedTab(url: address, title: title, icon: iconURL, state: problem == nil ? webView?.interactionState as? Data : nil)
    }

    /// Makes the page if there isn't one. A window a site opens has to be made with the
    /// configuration WebKit hands over, or the two pages can't talk to each other.
    @discardableResult
    func makePage(configuration: WKWebViewConfiguration? = nil) -> PageWebView {
        if let webView { return webView }
        let view = PageWebView(frame: CGRect(x: 0, y: 0, width: 1000, height: 700),
                               configuration: configuration ?? PageSetup.configuration(store: browser?.store ?? .default()))
        view.tab = self
        view.navigationDelegate = delegate
        view.uiDelegate = delegate
        view.allowsBackForwardNavigationGestures = true
        view.allowsLinkPreview = true
        #if os(macOS)
        view.allowsMagnification = true
        #else
        view.isFindInteractionEnabled = true
        #endif
        webView = view
        isPopup = configuration != nil
        view.pageZoom = zoom
        developerModeChanged()
        watch(view)
        #if os(macOS)
        soundWatch = WebKitExtras.watchSound(of: view) { [weak self] playing in self?.isPlayingSound = playing }
        #endif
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
            tab.addressChanged(to: view.url)
            // A page that changes its address without loading (most web apps) is a visit too.
            if !view.isLoading { tab.recordVisit() }
            tab.browser?.onChange()
        }
        follow(\.title) { tab, view in
            tab.title = view.title ?? ""
            if !tab.isPrivate, let url = tab.recorded, url == view.url { History.shared.describe(url, title: tab.title) }
        }
        follow(\.isLoading) { tab, view in tab.isLoading = view.isLoading }
        follow(\.estimatedProgress) { tab, view in tab.progress = view.estimatedProgress }
        follow(\.canGoBack) { tab, view in tab.canGoBack = view.canGoBack }
        follow(\.canGoForward) { tab, view in tab.canGoForward = view.canGoForward }
        follow(\.hasOnlySecureContent) { tab, _ in tab.judgeSecurity() }
        follow(\.themeColor) { tab, view in tab.themeColor = view.themeColor.map { Color($0) } }
        #if os(iOS)
        let top: @MainActor (Tab, PageWebView) -> Void = { tab, view in
            tab.topColor = PageColor(view.themeColor ?? view.underPageBackgroundColor)
        }
        follow(\.themeColor, top)
        follow(\.underPageBackgroundColor, top)
        // A page with the usual white doesn't count as a change.
        follow(\.isLoading, top)
        #endif
    }

    // MARK: The address

    /// WebKit already names the next page while the old one is still on screen. That name is
    /// only shown when the person asked for it, or when it can't be another site.
    private func addressChanged(to next: URL?) {
        guard next != url else { return }
        if asked == nil {
            if let committed {
                guard let next, Self.isSameSite(next, committed) else { return }
                if webView?.isLoading == false { self.committed = next }
            } else if isPopup { return }
        }
        url = next
    }

    private static func isSameSite(_ a: URL, _ b: URL) -> Bool {
        a.scheme == b.scheme && a.host() == b.host() && a.port == b.port
    }

    /// Something started to load. If it isn't what the person asked for, their address goes too.
    func started(_ navigation: WKNavigation?) {
        problem = nil
        guard asked != nil, navigation !== asked else { return }
        asked = nil
        url = committed ?? (isPopup ? nil : webView?.url)
        judgeSecurity()
    }

    /// A page opened: this is what is on screen now.
    func opened() {
        asked = nil
        committed = webView?.url
        url = committed
        loads += 1
        isScrolledDown = false
        link = nil
        judgeSecurity()
    }

    func failed(_ navigation: WKNavigation?, _ error: any Error) {
        // An older load, stopped because the person asked for another.
        if asked != nil, navigation !== asked { return }
        let failure = PageProblem(error, url: url, replacedPage: webView?.backForwardList.currentItem != nil)
        asked = nil
        url = committed ?? webView?.url
        problem = failure
        judgeSecurity()
    }

    private func judgeSecurity() {
        let isShown = asked == nil && committed?.scheme == "https"
        hasBadCertificate = isShown && CertificateExceptions.isUsed(by: committed?.host() ?? "")
        isSecure = isShown && !hasBadCertificate && webView?.hasOnlySecureContent == true
    }

    /// What the bar calls this page: its site, or what kind of page it is. Never the title,
    /// which a page can make look like a site's name.
    var place: String {
        if !host.isEmpty { return host }
        switch address?.scheme {
        case "file": return address?.lastPathComponent ?? "File"
        case nil where isLoading: return "Loading…"
        case nil, "about": return "Blank Page"
        case let scheme?: return "\(scheme):"
        }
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
        // A file on this Mac needs its own call, which opens that one file and no other.
        let page = makePage()
        asked = if let url, url.isFileURL { page.loadFileURL(url, allowingReadAccessTo: url) } else { page.load(request) }
        judgeSecurity()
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
        if !isPrivate { History.shared.visit(url, typed: wasTyped) }
        wasTyped = false
    }

    #if os(macOS)
    func toggleMute() {
        guard let webView else { return }
        isMuted.toggle()
        WebKitExtras.setMuted(isMuted, on: webView)
    }
    #endif

    // MARK: Developer Mode

    /// The phone or tablet this page is shown as.
    private(set) var device: DeviceSize?
    /// How much of the page's place the docked Web Inspector takes, so the bar stays off it.
    var dock = PageDock()

    func setDevice(_ device: DeviceSize?) {
        guard device != self.device else { return }
        self.device = device
        webView?.customUserAgent = device?.userAgent
        reload()
    }

    /// Lets the Web Inspector open on this page, or not.
    func developerModeChanged() {
        #if os(macOS)
        let isOn = DevMode.shared.isOn
        webView?.isInspectable = isOn
        webView.map { WebKitExtras.setInspectable(isOn, $0) }
        if !isOn { setDevice(nil) }
        #endif
    }

    private(set) var zoom = 1.0

    func setZoom(_ level: Double) {
        guard zoom != level else { return }
        zoom = level
        webView?.pageZoom = level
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
        for question in open { question.reply(.dismissed) }
    }

    /// The tab is closing: stop everything the page is doing.
    func close() {
        dismissQuestions()
        autofill.closed()
        watching = []
        guard let view = webView else { return }
        #if os(macOS)
        WebKitExtras.stopWatching(soundWatch)
        soundWatch = nil
        #endif
        isPlayingSound = false
        isMuted = false
        zoom = 1
        device = nil
        dock = PageDock()
        committed = nil
        asked = nil
        isPopup = false
        isSecure = false
        hasBadCertificate = false
        view.stopLoading()
        view.navigationDelegate = nil
        view.uiDelegate = nil
        view.removeFromSuperview()
        webView = nil
    }
}
