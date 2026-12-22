import Foundation
import SwiftUI
import WebKit

/// Why a page couldn't be shown.
struct PageProblem: Equatable {
    enum Kind: Equatable {
        case offline, notFound, refused, timedOut, crashed
        /// The site's certificate can't be trusted.
        case certificate
        case other(String)
    }

    var kind: Kind
    var url: URL?
    /// There was a page before this one, still there underneath.
    var replacedPage = false

    /// Nil when nothing went wrong that a person should hear about: a load they stopped, or
    /// one that turned into a download.
    init?(_ error: any Error, url: URL?, replacedPage: Bool) {
        let error = error as NSError
        self.url = (error.userInfo[NSURLErrorFailingURLErrorKey] as? URL) ?? url
        self.replacedPage = replacedPage
        guard error.domain == NSURLErrorDomain else {
            // 102: the load became a download or went to another app. 204: a media file took over.
            if error.domain == "WebKitErrorDomain", [102, 204].contains(error.code) { return nil }
            kind = .other(error.localizedDescription)
            return
        }
        switch error.code {
        case NSURLErrorCancelled: return nil
        case NSURLErrorNotConnectedToInternet, NSURLErrorNetworkConnectionLost, NSURLErrorDataNotAllowed: kind = .offline
        case NSURLErrorCannotFindHost, NSURLErrorDNSLookupFailed: kind = .notFound
        case NSURLErrorCannotConnectToHost: kind = .refused
        case NSURLErrorTimedOut: kind = .timedOut
        case NSURLErrorServerCertificateUntrusted, NSURLErrorServerCertificateHasBadDate,
             NSURLErrorServerCertificateHasUnknownRoot, NSURLErrorServerCertificateNotYetValid:
            kind = .certificate
        default: kind = .other(error.localizedDescription)
        }
    }

    init(crashed url: URL?) {
        kind = .crashed
        self.url = url
    }

    private var site: String { url?.host(percentEncoded: false) ?? "the site" }

    var title: String {
        switch kind {
        case .offline: "You're not connected"
        case .notFound: "Can't find \(site)"
        case .refused: Address.isLocal(url) ? "Nothing is running here" : "\(site) isn't answering"
        case .timedOut: "\(site) took too long"
        case .crashed: "This page stopped working"
        case .certificate: "This connection isn't private"
        case .other: "Can't open this page"
        }
    }

    var detail: String {
        switch kind {
        case .offline: "Check your internet connection and try again."
        case .notFound: "Check the address for typing mistakes."
        case .refused:
            Address.isLocal(url)
                ? "No server answers on \(url.map(Address.short) ?? site). The page opens by itself once one does."
                : "The site may be down, or it may have moved."
        case .timedOut: "The site may be busy. Try again in a moment."
        case .crashed: "It ran into a problem, or used too much memory."
        case .certificate:
            "\(site) can't prove it is really \(site). Someone could be reading or changing what you send."
        case .other(let reason): reason
        }
    }

    var icon: String {
        switch kind {
        case .offline: "wifi.slash"
        case .notFound: "magnifyingglass"
        case .refused: Address.isLocal(url) ? "powerplug" : "bolt.horizontal"
        case .timedOut: "clock"
        case .crashed: "exclamationmark.triangle"
        case .certificate: "lock.trianglebadge.exclamationmark"
        case .other: "exclamationmark.circle"
        }
    }
}

/// Certificates the person chose to accept anyway, until Brauser quits. Only that exact
/// certificate on that host: a different one asks again.
enum CertificateExceptions {
    private static var accepted: Set<String> = []
    /// The last one each host was refused for.
    private static var refused: [String: String] = [:]

    private static func key(_ trust: SecTrust, _ host: String) -> String? {
        guard let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate], let leaf = chain.first else { return nil }
        return host + " " + (SecCertificateCopyData(leaf) as Data).base64EncodedString()
    }

    /// Hosts whose latest connection used one.
    private static var used: Set<String> = []

    static func isAccepted(_ trust: SecTrust, host: String) -> Bool {
        guard let key = key(trust, host) else { return false }
        refused[host] = key
        let isAccepted = accepted.contains(key)
        if isAccepted { used.insert(bare(host)) } else { used.remove(bare(host)) }
        return isAccepted
    }

    static func isUsed(by host: String) -> Bool { used.contains(bare(host)) }

    private static func bare(_ host: String) -> String { host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]")) }

    static func acceptLast(for host: String) {
        if let key = refused[host] { accepted.insert(key) }
    }
}

/// Shown in place of a page that couldn't be opened.
struct PageProblemView: View {
    let problem: PageProblem
    let tab: Tab
    @State private var showsRisk = false

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: problem.icon)
                .font(.system(size: 38, weight: .light))
                .foregroundStyle(.secondary)
                .frame(height: 48)
            Text(problem.title)
                .font(.system(size: 24, weight: .semibold))
            Text(problem.detail)
                .font(.system(size: 14))
                .foregroundStyle(.secondary)
                .frame(maxWidth: 420)
            HStack(spacing: 10) {
                if problem.kind == .certificate {
                    Button("Go Back") { leave() }.buttonStyle(.glassProminent)
                    if !showsRisk { Button("More…") { showsRisk = true } }
                } else {
                    Button("Try Again") { tab.reload() }.buttonStyle(.glassProminent)
                    if let url = insecure { Button("Try Without Encryption") { tab.load(url) } }
                }
            }
            .buttonStyle(.glass)
            .controlSize(.large)
            .padding(.top, 8)
            if showsRisk, let url = problem.url, let host = url.host() {
                Button("Open \(host) anyway") {
                    CertificateExceptions.acceptLast(for: host)
                    tab.load(url)
                }
                .buttonStyle(.plain)
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .underline()
            }
        }
        .multilineTextAlignment(.center)
        .padding(32)
        .offset(y: -30)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.background)
        .animation(.easeOut(duration: 0.2), value: showsRisk)
        .task(id: problem) {
            // A development server that is still starting: open the page as soon as it is up.
            guard problem.kind == .refused, let url = problem.url, Address.isLocal(url), let host = url.host() else { return }
            let port = url.port ?? (url.scheme == "https" ? 443 : 80)
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                if !Task.isCancelled, await LocalServers.isOpen(port, host: host.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))) { return tab.reload() }
            }
        }
    }

    /// Some small sites have no encryption at all; typing their name tries it first.
    private var insecure: URL? {
        guard problem.kind == .refused || problem.kind == .timedOut, let url = problem.url, url.scheme == "https",
              var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        parts.scheme = "http"
        return parts.url
    }

    private func leave() {
        if problem.replacedPage { tab.goBack() } else { tab.browser?.close(tab) }
    }
}
