import Foundation

/// Which saved logins belong to which pages. A login saved on `accounts.example.com`
/// is offered on every `example.com` page, the way Safari does it.
enum SiteDomain {
    /// Suffixes under which unrelated people own sites, so `a.github.io` and
    /// `b.github.io` never share passwords. Not the full public suffix list, but the
    /// common ones.
    static let sharedSuffixes: Set<String> = [
        "co.uk", "org.uk", "ac.uk", "gov.uk", "me.uk", "ltd.uk", "plc.uk",
        "com.au", "net.au", "org.au", "edu.au", "gov.au", "co.nz", "org.nz",
        "co.jp", "ne.jp", "or.jp", "ac.jp", "co.kr", "or.kr", "co.in", "net.in", "org.in",
        "com.br", "net.br", "org.br", "com.mx", "com.ar", "com.co", "com.cn", "net.cn", "org.cn",
        "com.hk", "com.tw", "com.sg", "com.my", "com.tr", "com.ua", "co.za", "co.il", "co.id", "com.pl",
        "github.io", "gitlab.io", "vercel.app", "netlify.app", "pages.dev", "workers.dev",
        "herokuapp.com", "web.app", "firebaseapp.com", "blogspot.com", "azurewebsites.net",
        "cloudfront.net", "appspot.com", "fly.dev", "onrender.com", "glitch.me", "repl.co",
    ]

    /// A host as Brauser stores it: lower case, without a leading `www.`.
    static func normalized(_ host: String) -> String {
        let lower = host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
        return lower.hasPrefix("www.") ? String(lower.dropFirst(4)) : lower
    }

    /// The part of a host that one owner controls: `mail.google.com` → `google.com`,
    /// `shop.example.co.uk` → `example.co.uk`. IP addresses and `localhost` stay whole.
    static func registrable(_ host: String) -> String {
        let host = normalized(host)
        if host == "localhost" || isIPAddress(host) { return host }
        let labels = host.split(separator: ".").map(String.init)
        guard labels.count > 2 else { return host }
        let lastTwo = labels.suffix(2).joined(separator: ".")
        let keep = sharedSuffixes.contains(lastTwo) ? 3 : 2
        return labels.suffix(keep).joined(separator: ".")
    }

    static func isIPAddress(_ host: String) -> Bool {
        host.contains(":") || host.split(separator: ".").allSatisfy { !$0.isEmpty && $0.allSatisfy(\.isNumber) }
    }

    /// Whether a login saved for `saved` may be offered on `host`.
    static func sameSite(_ saved: String, _ host: String) -> Bool {
        registrable(saved) == registrable(host)
    }

    /// Whether a page on `host` may use passkeys for the relying party `rpID`
    /// (WebAuthn: the RP ID is the host or a parent of it, but not a shared suffix).
    static func isValidRPID(_ rpID: String, for host: String) -> Bool {
        let rpID = rpID.lowercased(), host = host.lowercased()
        guard !rpID.isEmpty, !isIPAddress(host) else { return false }
        if host == "localhost" || host.hasSuffix(".localhost") { return rpID == host || rpID == "localhost" }
        guard rpID == host || host.hasSuffix("." + rpID) else { return false }
        let owned = registrable(host)
        return rpID == owned || rpID.hasSuffix("." + owned)
    }
}
