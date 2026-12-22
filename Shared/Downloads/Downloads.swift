import Foundation
import Observation
import WebKit

/// One file being downloaded, or already downloaded.
@Observable
final class DownloadItem: Identifiable {
    enum State: Equatable {
        case running, finished
        case failed(String)
    }

    let id = UUID()
    let date: Date
    /// From a private window: never remembered, and off the list once those are closed.
    let isPrivate: Bool
    fileprivate(set) var name: String
    fileprivate(set) var state: State
    fileprivate(set) var received: Int64 = 0
    /// Zero while the site hasn't said how big the file is.
    fileprivate(set) var expected: Int64 = 0
    /// Where the finished file is.
    fileprivate(set) var file: URL?

    @ObservationIgnored fileprivate var download: WKDownload?
    /// Where it is written while it downloads.
    @ObservationIgnored fileprivate var partial: URL?
    @ObservationIgnored fileprivate var request: URLRequest?

    fileprivate init(name: String, state: State, date: Date = .now, isPrivate: Bool = false) {
        self.isPrivate = isPrivate
        self.name = name
        self.state = state
        self.date = date
    }

    /// From 0 to 1, or nil while the size isn't known.
    var fraction: Double? {
        expected > 0 ? min(Double(received) / Double(expected), 1) : nil
    }

    /// The small line under the name: how far it is, how big it is, or what went wrong.
    var detail: String {
        func size(_ bytes: Int64) -> String { bytes.formatted(.byteCount(style: .file)) }
        return switch state {
        case .running where expected > 0: "\(size(received)) of \(size(expected))"
        case .running: received > 0 ? size(received) : "Starting…"
        case .finished: size(received)
        case .failed(let reason): reason
        }
    }

    /// Only a plain request can be sent again: a form's answer or a file the page made can't.
    var canRetry: Bool {
        guard case .failed = state, let request else { return false }
        return ["http", "https"].contains(request.url?.scheme ?? "") && (request.httpMethod ?? "GET") == "GET"
    }
}

/// Everything Brauser downloads. Files go to the Downloads folder on the Mac, and to Brauser's
/// folder in the Files app on the iPhone. Nothing is ever opened by itself.
@Observable
final class Downloads: NSObject {
    static let shared = Downloads(folder: Downloads.standardFolder, defaults: .standard)

    /// Newest first.
    private(set) var items: [DownloadItem] = []
    /// The one to show above the input for a moment: it just started, finished or failed.
    private(set) var highlight: DownloadItem?

    let folder: URL
    /// Remembers finished downloads between launches; nil in tests.
    @ObservationIgnored private let defaults: UserDefaults?
    @ObservationIgnored private var highlightTask: Task<Void, Never>?
    @ObservationIgnored private var progressTask: Task<Void, Never>?

    private static let storageKey = "downloads"
    private static let remembered = 50

    init(folder: URL, defaults: UserDefaults?) {
        self.folder = folder
        self.defaults = defaults
        super.init()
        load()
        Self.removeOldPartials()
    }

    var isRunning: Bool { items.contains { $0.state == .running } }

    // MARK: Starting and stopping

    /// Takes over a download WebKit has just started.
    func adopt(_ download: WKDownload, isPrivate: Bool = false) {
        let item = DownloadItem(name: download.originalRequest?.url?.lastPathComponent ?? "", state: .running, isPrivate: isPrivate)
        if item.name.isEmpty || item.name == "/" { item.name = "Download" }
        item.download = download
        item.request = download.originalRequest
        download.delegate = self
        items.insert(item, at: 0)
        show(item, for: .seconds(5))
        followProgress()
    }

    /// Downloads an address with the page's own cookies and session.
    func start(_ request: URLRequest, in webView: WKWebView, isPrivate: Bool = false) {
        webView.startDownload(using: request) { [weak self] download in self?.adopt(download, isPrivate: isPrivate) }
    }

    /// Stops a running download and takes it off the list.
    func cancel(_ item: DownloadItem) {
        let download = item.download
        item.download = nil
        download?.delegate = nil
        download?.cancel { _ in }
        discardPartial(of: item)
        remove(item)
    }

    /// Starts a failed download again from the beginning.
    func retry(_ item: DownloadItem, in webView: WKWebView) {
        guard item.canRetry, let request = item.request else { return }
        remove(item)
        start(request, in: webView, isPrivate: item.isPrivate)
    }

    /// Takes a line off the list. The file itself stays where it is.
    func remove(_ item: DownloadItem) {
        items.removeAll { $0.id == item.id }
        if highlight?.id == item.id { highlight = nil }
        save()
    }

    /// Empties the list, except for what is still running. The files stay.
    func clear() {
        items.removeAll { $0.state != .running }
        if let highlight, highlight.state != .running { self.highlight = nil }
        save()
    }

    /// The last private window closed. The files stay, like everything saved on purpose.
    func forgetPrivate() {
        items.removeAll { $0.isPrivate && $0.state != .running }
        if let highlight, highlight.isPrivate { self.highlight = nil }
    }

    // MARK: Progress

    private func show(_ item: DownloadItem, for duration: Duration) {
        highlight = item
        highlightTask?.cancel()
        highlightTask = Task { [weak self] in
            try? await Task.sleep(for: duration)
            guard !Task.isCancelled else { return }
            self?.highlight = nil
        }
    }

    /// Reads the progress a few times a second: WebKit reports it far more often than that,
    /// and not on the main thread.
    private func followProgress() {
        guard progressTask == nil else { return }
        progressTask = Task { [weak self] in
            while let self, self.isRunning, !Task.isCancelled {
                for item in self.items { self.readProgress(of: item) }
                try? await Task.sleep(for: .milliseconds(250))
            }
            self?.progressTask = nil
        }
    }

    private func readProgress(of item: DownloadItem) {
        guard let progress = item.download?.progress else { return }
        if item.received != progress.completedUnitCount { item.received = progress.completedUnitCount }
        let expected = max(progress.totalUnitCount, 0)
        if item.expected != expected { item.expected = expected }
    }

    private func item(for download: WKDownload) -> DownloadItem? {
        items.first { $0.download === download }
    }

    private func fail(_ item: DownloadItem, _ reason: String) {
        item.download = nil
        item.state = .failed(reason)
        discardPartial(of: item)
        show(item, for: .seconds(8))
    }

    // MARK: Files

    /// The Downloads folder, or on the iPhone the folder the Files app shows as "Brauser".
    static var standardFolder: URL {
        #if os(macOS)
        URL.downloadsDirectory.resolvingSymlinksInPath()
        #else
        URL.documentsDirectory
        #endif
    }

    /// Files are written here first, so a half-finished one never looks like a real one.
    private static let partials = URL.temporaryDirectory.appending(path: "BrauserDownloads", directoryHint: .isDirectory)

    private func discardPartial(of item: DownloadItem) {
        guard let partial = item.partial else { return }
        item.partial = nil
        try? FileManager.default.removeItem(at: partial.deletingLastPathComponent())
    }

    /// What a crash or a quit left behind. Only old ones: another copy of Brauser may be running.
    private static func removeOldPartials() {
        let files = FileManager.default
        let found = (try? files.contentsOfDirectory(at: partials, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        for url in found {
            let changed = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .now
            if changed < .now.addingTimeInterval(-2 * 24 * 3600) { try? files.removeItem(at: url) }
        }
    }

    /// A file name from a site, made safe: no folders, not hidden, and no invisible characters
    /// that make "exe.pdf" out of "fdp.exe".
    static func safeName(_ suggested: String) -> String {
        func isHidden(_ scalar: Unicode.Scalar) -> Bool {
            switch scalar.value {
            case 0x200E, 0x200F, 0x2028...0x202E, 0x2066...0x2069: true
            default: CharacterSet.controlCharacters.contains(scalar)
            }
        }
        var scalars = String.UnicodeScalarView()
        scalars.append(contentsOf: suggested.unicodeScalars.filter { !isHidden($0) })
        var name = String(scalars)
        name = name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        name = name.trimmingCharacters(in: .whitespaces)
        while name.hasPrefix(".") { name.removeFirst() }
        if name.isEmpty { return "Download" }
        // A file name can hold 255 bytes; leave room for a number.
        let (base, ext) = split(name)
        var short = base
        while (short + ext).utf8.count > 240, !short.isEmpty { short.removeLast() }
        return short.isEmpty ? String(name.prefix(60)) : short + ext
    }

    /// "report.pdf", then "report 2.pdf", "report 3.pdf": never over a file that is there.
    static func freeURL(for name: String, in folder: URL) -> URL {
        let (base, ext) = split(name)
        var url = folder.appending(path: name, directoryHint: .notDirectory)
        var number = 2
        while FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) {
            url = folder.appending(path: "\(base) \(number)\(ext)", directoryHint: .notDirectory)
            number += 1
        }
        return url
    }

    /// The name and its ending with the dot; "archive.tar.gz" ends in ".tar.gz".
    private static func split(_ name: String) -> (String, String) {
        let ns = name as NSString
        guard !ns.pathExtension.isEmpty else { return (name, "") }
        let base = ns.deletingPathExtension as NSString
        if base.pathExtension == "tar" { return (base.deletingPathExtension, ".tar.\(ns.pathExtension)") }
        return (base as String, ".\(ns.pathExtension)")
    }

    // MARK: Remembering

    private struct Record: Codable {
        var name: String
        var size: Int64
        var date: Date
    }

    private func save() {
        guard let defaults else { return }
        let records = items.filter { $0.state == .finished && !$0.isPrivate }.prefix(Self.remembered)
            .map { Record(name: $0.name, size: $0.received, date: $0.date) }
        defaults.set(try? JSONEncoder().encode(records), forKey: Self.storageKey)
    }

    /// Only the names are kept, not the paths: an iPhone app's folder moves with every update.
    /// A file that was moved or deleted since is left out.
    private func load() {
        guard let data = defaults?.data(forKey: Self.storageKey),
              let records = try? JSONDecoder().decode([Record].self, from: data) else { return }
        items = records.compactMap { record in
            let file = folder.appending(path: record.name, directoryHint: .notDirectory)
            guard FileManager.default.fileExists(atPath: file.path(percentEncoded: false)) else { return nil }
            let item = DownloadItem(name: record.name, state: .finished, date: record.date)
            item.received = record.size
            item.file = file
            return item
        }
    }
}

// MARK: - WebKit's side

extension Downloads: WKDownloadDelegate {
    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String,
                  completionHandler: @escaping @MainActor (URL?) -> Void) {
        guard let item = item(for: download) else { return completionHandler(nil) }
        // A link that says "download" can still lead to an error page.
        if let status = (response as? HTTPURLResponse)?.statusCode, status >= 400 {
            fail(item, status == 404 ? "The file isn't there anymore" : "The site refused (error \(status))")
            return completionHandler(nil)
        }
        item.name = Self.safeName(suggestedFilename)
        let place = Self.partials.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        do {
            try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
        } catch {
            fail(item, "Couldn't save the file")
            return completionHandler(nil)
        }
        let partial = place.appending(path: item.name, directoryHint: .notDirectory)
        item.partial = partial
        completionHandler(partial)
    }

    func downloadDidFinish(_ download: WKDownload) {
        guard let item = item(for: download), let partial = item.partial else { return }
        do {
            let file = Self.freeURL(for: item.name, in: folder)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try FileManager.default.moveItem(at: partial, to: file)
            let size = try? FileManager.default.attributesOfItem(atPath: file.path(percentEncoded: false))[.size] as? Int64
            item.received = size ?? item.received
            item.name = file.lastPathComponent
            item.file = file
            item.download = nil
            item.state = .finished
            discardPartial(of: item)
            show(item, for: .seconds(8))
            save()
        } catch {
            fail(item, "Couldn't save it to \(folder.lastPathComponent)")
        }
    }

    func download(_ download: WKDownload, didFailWithError error: any Error, resumeData: Data?) {
        guard let item = item(for: download) else { return }
        fail(item, error.localizedDescription)
    }
}
