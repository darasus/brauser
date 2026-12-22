#if os(macOS)
import AppKit
#else
import UIKit
#endif
import Observation
import WebKit

/// The kind of sign-in field that has focus.
enum FieldKind: String, Sendable {
    case username, password, newPassword
}

/// One row in the suggestions menu under a sign-in field.
enum AutofillItem: Identifiable, Equatable {
    case login(SavedLogin)
    case passkey(SavedPasskey)
    case strongPassword(String)

    var id: String {
        switch self {
        case .login(let login): "login-\(login.id)"
        case .passkey(let passkey): "passkey-\(passkey.id)"
        case .strongPassword: "strong"
        }
    }
}

/// The suggestions menu, drawn by `AutofillMenuView` over the page.
struct AutofillMenu: Equatable {
    var tabID: UUID
    /// The document the field is in, by the name its script gave it.
    var document: String
    var kind: FieldKind
    /// The field, in the page's viewport (points).
    var field: CGRect
    var host: String
    var items: [AutofillItem]
    var selection: Int?
}

/// A site asked to sign in with a passkey and more than one fits.
struct PasskeyChoice: Equatable {
    var tabID: UUID
    var requestID: Int
    var rpID: String
    var passkeys: [SavedPasskey]
}

/// Brauser's password manager at work: what to suggest in sign-in fields, filling them,
/// offering to save what was typed, and answering sites' passkey requests.
@Observable
final class Autofill {
    static let shared = Autofill()

    let vault = PasswordVault.shared
    private(set) var menu: AutofillMenu?
    /// On the iPhone: the saved passwords screen is wanted (from the menu's "Passwords…").
    var showPasswords = false
    /// "Save this password?", shown above the bar.
    private(set) var offer: SaveOffer?
    private(set) var choice: PasskeyChoice?

    /// The windows the offer and the choice belong to: only those show them.
    private(set) weak var offerWindow: BrowserModel?
    private(set) weak var choiceWindow: BrowserModel?
    @ObservationIgnored private weak var menuPage: PageAutofill?
    @ObservationIgnored private var offerTask: Task<Void, Never>?
    @ObservationIgnored private var choiceContinuation: CheckedContinuation<SavedPasskey?, Never>?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    init() {
        // Sleeping or locking the screen (on a phone: leaving the app) ends the grace
        // period after Touch ID or Face ID.
        #if os(macOS)
        let center = NSWorkspace.shared.notificationCenter
        let names = [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification, NSWorkspace.sessionDidResignActiveNotification]
        #else
        let center = NotificationCenter.default
        let names = [UIApplication.didEnterBackgroundNotification, UIApplication.protectedDataWillBecomeUnavailableNotification]
        #endif
        for name in names {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { PasswordVault.shared.lock() }
            })
        }
    }

    // MARK: The menu

    func fieldFocused(_ page: PageAutofill, kind: FieldKind, field: CGRect, host: String, document: String) {
        guard let tab = page.tab else { return }
        var items: [AutofillItem] = []
        switch kind {
        case .newPassword:
            items = [.strongPassword(PasswordGenerator.make())]
        case .username, .password:
            if let request = page.conditional?.request, SiteDomain.isValidRPID(request.rpID, for: host) {
                items += vault.passkeys(for: request.rpID, allowed: request.allowed).map(AutofillItem.passkey)
            }
            var logins = vault.logins(for: host)
            // On the password step of a two-step sign-in, the account from the first step goes first.
            if kind == .password, let earlier = page.recentUsername(for: host),
               let index = logins.firstIndex(where: { $0.username.caseInsensitiveCompare(earlier) == .orderedSame }) {
                logins.insert(logins.remove(at: index), at: 0)
            }
            items += logins.map(AutofillItem.login)
        }
        guard !items.isEmpty else {
            closeMenu()
            return
        }
        let keepSelection = menu?.tabID == tab.id && menu?.kind == kind ? menu?.selection : nil
        menuPage = page
        menu = AutofillMenu(tabID: tab.id, document: document, kind: kind, field: field, host: host, items: items,
                            selection: keepSelection.flatMap { $0 < items.count ? $0 : nil })
        syncMenuState()
    }

    func fieldMoved(_ page: PageAutofill, to field: CGRect) {
        guard menuPage === page, menu != nil else { return }
        menu?.field = field
    }

    func fieldLeft(_ page: PageAutofill) {
        guard menuPage === page else { return }
        menu = nil
        menuPage = nil
    }

    func closeMenu() {
        guard menu != nil else { return }
        menu = nil
        syncMenuState()
        menuPage = nil
    }

    func key(_ key: String, from page: PageAutofill) {
        guard menuPage === page, var menu else { return }
        switch key {
        case "ArrowDown":
            menu.selection = min((menu.selection ?? -1) + 1, menu.items.count - 1)
        case "ArrowUp":
            menu.selection = max((menu.selection ?? menu.items.count) - 1, 0)
        case "Enter":
            if let selection = menu.selection { pick(menu.items[selection]) }
            return
        default:
            closeMenu()
            return
        }
        self.menu = menu
        syncMenuState()
    }

    func select(_ index: Int?) {
        guard menu != nil else { return }
        menu?.selection = index
    }

    func pick(_ item: AutofillItem) {
        guard let menu, let page = menuPage, let tab = page.tab else { return }
        let host = menu.host
        closeMenu()
        Task {
            switch item {
            case .login(let login):
                guard await vault.verify("fill your password for \(host)") else { return }
                if await fill(tab, document: menu.document, username: login.username, password: login.password) { vault.markUsed(login) }
            case .passkey(let passkey):
                await page.finishConditional(with: passkey)
            case .strongPassword(let password):
                if await fill(tab, document: menu.document, username: nil, password: password) {
                    tab.browser?.say("Strong password filled. Brauser saves it when you sign up.")
                }
            }
        }
    }

    /// The page may have changed while Touch ID was up, so its script checks that it is still
    /// the document the menu was for, in the same breath as it fills.
    private func fill(_ tab: Tab, document: String, username: String?, password: String?) async -> Bool {
        var arguments: [String: Any] = ["d": document]
        arguments["u"] = username ?? NSNull()
        arguments["p"] = password ?? NSNull()
        let filled = try? await tab.run(
            "return window.__brauserPasswords ? window.__brauserPasswords.fill(u, p, d) : false",
            arguments
        )
        return filled as? Bool ?? false
    }

    /// Tells the page script whether arrow keys and Return belong to the menu.
    private func syncMenuState() {
        guard let tab = menuPage?.tab else { return }
        let open = menu != nil, selected = menu?.selection != nil
        Task {
            _ = try? await tab.run(
                "window.__brauserPasswords && window.__brauserPasswords.setMenu(open, selected)",
                ["open": open, "selected": selected]
            )
        }
    }

    // MARK: Saving

    func signedIn(_ page: PageAutofill, host: String, username: String, password: String) {
        var username = username
        if username.isEmpty, let earlier = page.recentUsername(for: host) { username = earlier }
        // A private window leaves nothing behind that wasn't asked for.
        guard page.tab?.isPrivate != true, let next = vault.offer(site: host, username: username, password: password) else { return }
        // A click and the form's submit often both report one sign-in; the last one wins.
        let window = page.tab?.browser
        offerTask?.cancel()
        offerTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            self?.offerWindow = window
            self?.offer = next
        }
    }

    func save() {
        guard let offer else { return }
        vault.accept(offer)
        self.offer = nil
        if case .update = offer { offerWindow?.say("Password updated") } else { offerWindow?.say("Password saved") }
    }

    func neverSave() {
        guard let offer else { return }
        vault.never(for: offer.site)
        self.offer = nil
    }

    func notNow() { offer = nil }

    // MARK: Passkeys

    /// Answers a site's WebAuthn call. The answer goes back to the page as the credential.
    func handle(_ request: PasskeyRequest, from page: PageAutofill) async -> [String: Any] {
        closeMenu()
        switch request.kind {
        case .create:
            let existing = vault.passkeys(for: request.rpID)
            if existing.contains(where: { request.excluded.contains($0.credentialID) }) {
                page.tab?.browser?.say("You already have a passkey for this account in Brauser")
                return WebAuthn.Failure.invalidState.reply
            }
            let account = request.userName.isEmpty ? request.displayName : request.userName
            guard await vault.verifyNow("save a passkey for \(account) on \(request.rpID)") else {
                return WebAuthn.Failure.notAllowed.reply
            }
            do {
                let (passkey, reply) = try request.register()
                vault.add(passkey)
                page.tab?.browser?.say("Passkey saved for \(request.rpID)")
                return reply
            } catch let failure as WebAuthn.Failure {
                page.tab?.browser?.say(failure.message)
                return failure.reply
            } catch {
                return WebAuthn.Failure.notAllowed.reply
            }

        case .get:
            let candidates = vault.passkeys(for: request.rpID, allowed: request.allowed)
            guard !candidates.isEmpty else {
                page.tab?.browser?.say("No passkey for \(request.rpID) in Brauser")
                return WebAuthn.Failure.notAllowed.reply
            }
            let chosen: SavedPasskey?
            if candidates.count == 1 {
                chosen = candidates[0]
            } else {
                chosen = await choose(from: candidates, for: request, page: page)
            }
            guard let chosen else { return WebAuthn.Failure.notAllowed.reply }
            return await signIn(request, with: chosen)

        case .conditionalGet:
            // Waits until the person picks a passkey in a sign-in field's menu.
            return await page.waitForPick(request).value
        }
    }

    func signIn(_ request: PasskeyRequest, with passkey: SavedPasskey) async -> [String: Any] {
        guard await vault.verifyNow("sign in to \(request.rpID) as \(passkey.label)") else {
            return WebAuthn.Failure.notAllowed.reply
        }
        do {
            let reply = try request.assert(with: passkey)
            vault.markUsed(passkey)
            return reply
        } catch {
            return WebAuthn.Failure.notAllowed.reply
        }
    }

    private func choose(from passkeys: [SavedPasskey], for request: PasskeyRequest, page: PageAutofill) async -> SavedPasskey? {
        guard let tab = page.tab else { return nil }
        finishChoice(nil)
        return await withCheckedContinuation { continuation in
            choiceContinuation = continuation
            choiceWindow = tab.browser
            choice = PasskeyChoice(tabID: tab.id, requestID: request.requestID, rpID: request.rpID, passkeys: passkeys)
        }
    }

    /// The person picked a passkey on the card (or cancelled with nil).
    func finishChoice(_ passkey: SavedPasskey?) {
        choice = nil
        choiceContinuation?.resume(returning: passkey)
        choiceContinuation = nil
    }

    func aborted(_ requestID: Int, on page: PageAutofill) {
        if let choice, choice.requestID == requestID, choice.tabID == page.tab?.id { finishChoice(nil) }
    }

    // MARK: Elsewhere

    func offer(for browser: BrowserModel) -> SaveOffer? { offerWindow === browser ? offer : nil }
    func choice(for browser: BrowserModel) -> PasskeyChoice? { choiceWindow === browser ? choice : nil }

    /// Escape: close whatever the password manager shows.
    func cancel() {
        closeMenu()
        offer = nil
        finishChoice(nil)
    }

    func tabChanged() { closeMenu() }

    func closed(_ page: PageAutofill) {
        fieldLeft(page)
        if let choice, choice.tabID == page.tab?.id { finishChoice(nil) }
    }
}

/// A WebAuthn answer, carried across `await`s.
struct PasskeyReply: @unchecked Sendable {
    var value: [String: Any]
}

/// The password manager's part of one tab: its page script's messages and a passkey
/// request that waits for the person to pick in the menu.
final class PageAutofill {
    weak var tab: Tab?
    private(set) var conditional: (request: PasskeyRequest, continuation: CheckedContinuation<PasskeyReply, Never>)?
    private var username: (value: String, host: String, at: Date)?

    var autofill: Autofill { .shared }

    /// The account typed on the first step of a two-step sign-in, for the next few minutes.
    func recentUsername(for host: String) -> String? {
        guard let username, SiteDomain.sameSite(username.host, host), Date.now.timeIntervalSince(username.at) < 600 else { return nil }
        return username.value
    }

    func received(_ body: [String: Any], host: String) {
        let host = SiteDomain.normalized(host)
        switch body["type"] as? String {
        case "focus":
            guard let kind = (body["kind"] as? String).flatMap(FieldKind.init), let rect = place(body["rect"]),
                  let document = body["document"] as? String else { return }
            autofill.fieldFocused(self, kind: kind, field: rect, host: host, document: document)
        case "move":
            if let rect = place(body["rect"]) { autofill.fieldMoved(self, to: rect) }
        case "dismiss":
            autofill.fieldLeft(self)
        case "key":
            if let key = body["key"] as? String { autofill.key(key, from: self) }
        case "username":
            if let value = body["username"] as? String, !value.isEmpty { username = (value, host, .now) }
        case "submit":
            guard let password = body["password"] as? String, !password.isEmpty else { return }
            autofill.signedIn(self, host: host, username: body["username"] as? String ?? "", password: password)
        default:
            break
        }
    }

    /// Where a field is on screen: the page measures in its own points, which zoom makes bigger.
    private func place(_ any: Any?) -> CGRect? {
        let zoom = tab?.webView?.pageZoom ?? 1
        return Self.rect(any)?.applying(CGAffineTransform(scaleX: zoom, y: zoom))
    }

    private static func rect(_ any: Any?) -> CGRect? {
        guard let dict = any as? [String: Any],
              let x = (dict["x"] as? NSNumber)?.doubleValue, let y = (dict["y"] as? NSNumber)?.doubleValue,
              let w = (dict["w"] as? NSNumber)?.doubleValue, let h = (dict["h"] as? NSNumber)?.doubleValue
        else { return nil }
        return CGRect(x: x, y: y, width: w, height: h)
    }

    // MARK: Passkeys picked in the menu

    func waitForPick(_ request: PasskeyRequest) async -> PasskeyReply {
        // A page asks again when it reloads its sign-in form; the newer request wins.
        conditional?.continuation.resume(returning: PasskeyReply(value: WebAuthn.Failure.aborted.reply))
        return await withCheckedContinuation { continuation in
            conditional = (request, continuation)
        }
    }

    func finishConditional(with passkey: SavedPasskey) async {
        guard let pending = conditional else { return }
        let reply = await autofill.signIn(pending.request, with: passkey)
        // Touch ID cancelled: the request stays, so the person can pick again.
        guard reply["error"] == nil else { return }
        // The page may have replaced or dropped the request while Touch ID was up.
        guard let current = conditional, current.request.challenge == pending.request.challenge else { return }
        conditional = nil
        current.continuation.resume(returning: PasskeyReply(value: reply))
    }

    /// The tab is closing. A request that still waits has to be answered.
    func closed() {
        conditional?.continuation.resume(returning: PasskeyReply(value: WebAuthn.Failure.aborted.reply))
        conditional = nil
        autofill.closed(self)
    }

    func abort(_ requestID: Int) {
        if let pending = conditional, pending.request.requestID == requestID {
            conditional = nil
            pending.continuation.resume(returning: PasskeyReply(value: WebAuthn.Failure.aborted.reply))
        }
        autofill.aborted(requestID, on: self)
    }
}

/// Messages from `Autofill.js` (Brauser's content world, main frame).
final class PasswordMessages: NSObject, WKScriptMessageHandler {
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.frameInfo.isMainFrame, let body = message.body as? [String: Any],
              let page = (message.webView as? PageWebView)?.tab?.autofill else { return }
        page.received(body, host: message.frameInfo.securityOrigin.host)
    }
}

/// WebAuthn calls from `Passkeys.js` (the page's world, main frame). The origin comes from
/// WebKit's frame info, not from anything the page says.
final class PasskeyMessages: NSObject, WKScriptMessageHandlerWithReply {
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) async -> (Any?, String?) {
        guard let page = (message.webView as? PageWebView)?.tab?.autofill,
              message.frameInfo.isMainFrame, let body = message.body as? [String: Any] else {
            return (WebAuthn.Failure.notAllowed.reply, nil)
        }
        if body["type"] as? String == "abort" {
            page.abort((body["id"] as? NSNumber)?.intValue ?? 0)
            return (["ok": true], nil)
        }
        let origin = message.frameInfo.securityOrigin
        switch PasskeyRequest.read(body, scheme: origin.protocol, host: origin.host, port: origin.port) {
        case .failure(let failure):
            return (failure.reply, nil)
        case .success(let request):
            return (await page.autofill.handle(request, from: page), nil)
        }
    }
}
