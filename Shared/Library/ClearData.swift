import SwiftUI
import WebKit

/// Forgetting what was browsed: for how far back, and what.
enum ClearData {
    enum Range: String, CaseIterable, Identifiable {
        case hour, today, week, all
        var id: String { rawValue }

        var title: String {
            switch self {
            case .hour: "Last Hour"
            case .today: "Today"
            case .week: "Last 7 Days"
            case .all: "All Time"
            }
        }

        func start(now: Date = .now) -> Date {
            switch self {
            case .hour: now.addingTimeInterval(-3600)
            case .today: Calendar.current.startOfDay(for: now)
            case .week: now.addingTimeInterval(-7 * 86_400)
            case .all: .distantPast
            }
        }
    }

    private static let caches: Set<String> = [WKWebsiteDataTypeDiskCache, WKWebsiteDataTypeMemoryCache, WKWebsiteDataTypeFetchCache]

    static func clear(_ range: Range, history: Bool, cookies: Bool, cache: Bool) async {
        let start = range.start()
        if history {
            History.shared.remove(since: start)
            Session.shared.forgetClosed()
        }
        var types: Set<String> = []
        if cache { types.formUnion(caches) }
        if cookies { types.formUnion(WKWebsiteDataStore.allWebsiteDataTypes().subtracting(caches)) }
        if !types.isEmpty { await WKWebsiteDataStore.default().removeData(ofTypes: types, modifiedSince: start) }
        if cache { URLCache.shared.removeAllCachedResponses() }
    }
}

/// The card that asks what to forget. Passwords and bookmarks are never part of it.
struct ClearDataCard: View {
    let model: AppModel
    @State private var range = ClearData.Range.hour
    @State private var history = true
    @State private var cookies = true
    @State private var cache = true
    @State private var working = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Clear Browsing Data").font(.system(size: 15, weight: .semibold))
            Picker("From", selection: $range) { ForEach(ClearData.Range.allCases) { Text($0.title).tag($0) } }
                .fixedSize()
            VStack(alignment: .leading, spacing: 8) {
                Toggle("History", isOn: $history)
                Toggle("Cookies and what sites saved (signs you out)", isOn: $cookies)
                Toggle("Cached files", isOn: $cache)
            }
            #if os(macOS)
            .toggleStyle(.checkbox)
            #endif
            Text("Bookmarks and saved passwords stay.").font(.system(size: 12)).foregroundStyle(.secondary)
            HStack {
                if working { ProgressView().controlSize(.small) }
                Spacer()
                Button("Cancel") { model.dismissCard() }
                Button("Clear", role: .destructive) {
                    working = true
                    Task {
                        await ClearData.clear(range, history: history, cookies: cookies, cache: cache)
                        model.dismissCard()
                        model.show("Browsing data cleared")
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(working || !(history || cookies || cache))
            }
        }
        .font(.system(size: 14))
    }
}
