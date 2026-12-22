import Foundation
import Network
import Observation

/// A web server running on this computer.
struct LocalServer: Identifiable, Equatable {
    let port: Int
    var title: String
    var id: Int { port }
    var url: URL { URL(string: "http://localhost:\(port)")! }
}

/// Finds the web servers running on this computer, for the start page. A port is only knocked
/// on while the start page is open, and asked for its page once, so a server's log stays quiet.
@Observable
final class LocalServers {
    static let shared = LocalServers()

    private(set) var list: [LocalServer] = []
    /// Ports that answer but aren't websites, such as AirPlay's on 5000.
    @ObservationIgnored private var ignored: Set<Int> = []

    /// Where the usual tools start: Next and Rails, Vite, Astro, Angular, Wrangler, Django, Storybook, Hugo and others.
    static let ports = [3000, 3001, 3002, 3003, 3004, 3005, 3333, 4000, 4173, 4200, 4321, 5000, 5001, 5173, 5174, 5175, 5500,
                        6006, 7000, 8000, 8001, 8080, 8081, 8787, 8788, 8888, 9000, 1313, 1234, 2368]

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 3
        return URLSession(configuration: configuration)
    }()

    /// Keeps the list up to date until the task is cancelled.
    func watch() async {
        while !Task.isCancelled {
            await look()
            try? await Task.sleep(for: .seconds(3))
        }
    }

    func look() async {
        let open = await withTaskGroup(of: Int?.self) { group in
            for port in Self.ports { group.addTask { await Self.isOpen(port) ? port : nil } }
            var open: Set<Int> = []
            for await port in group { if let port { open.insert(port) } }
            return open
        }
        guard !Task.isCancelled else { return }
        ignored.formIntersection(open)
        var next = list.filter { open.contains($0.port) }
        for port in open.subtracting(next.map(\.port)).subtracting(ignored) {
            if let title = await Self.title(of: port) { next.append(LocalServer(port: port, title: title)) } else { ignored.insert(port) }
        }
        next.sort { $0.port < $1.port }
        if next != list { list = next }
    }

    /// The page's title, "" when it has none, nil when this is no website.
    private static func title(of port: Int) async -> String? {
        guard let (data, response) = try? await session.data(from: URL(string: "http://localhost:\(port)/")!),
              let http = response as? HTTPURLResponse else { return nil }
        if http.value(forHTTPHeaderField: "Server")?.hasPrefix("AirTunes") == true { return nil }
        return title(in: String(decoding: data.prefix(100_000), as: UTF8.self))
    }

    static func title(in html: String) -> String {
        guard let match = html.firstMatch(of: /<title[^>]*>(.*?)<\/title>/.ignoresCase().dotMatchesNewlines()) else { return "" }
        return String(match.output.1).replacing(/\s+/, with: " ").replacingOccurrences(of: "&amp;", with: "&").trimmingCharacters(in: .whitespaces)
    }

    /// Whether something listens on a port of this computer.
    static func isOpen(_ port: Int, host: String = "localhost") async -> Bool {
        guard let number = NWEndpoint.Port(rawValue: UInt16(clamping: port)) else { return false }
        let connection = NWConnection(host: NWEndpoint.Host(host), port: number, using: .tcp)
        let answer = AsyncStream<Bool> { stream in
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready: stream.yield(true); stream.finish()
                // Refused: Network would wait for something to change.
                case .waiting, .failed: stream.yield(false); stream.finish()
                default: break
                }
            }
            connection.start(queue: .global(qos: .utility))
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 1) { stream.finish() }
        }
        defer { connection.cancel() }
        for await open in answer { return open }
        return false
    }
}
