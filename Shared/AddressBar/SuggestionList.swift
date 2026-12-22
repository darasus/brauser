import SwiftUI

/// What the typed text could mean, above the bar. The first line is what Return opens.
struct SuggestionList: View {
    let bar: BarModel
    @State private var hovered: String?

    #if os(macOS)
    private let height: CGFloat = 38
    #else
    private let height: CGFloat = 48
    #endif

    var body: some View {
        VStack(spacing: 1) {
            ForEach(Array(bar.rows.enumerated()), id: \.element.id) { index, row in
                Button { bar.choose(row, inNewTab: Self.wantsNewTab) } label: { line(row, selected: bar.selected == index) }
                    .buttonStyle(.plain)
                    .focusable(false)
                    .onHover { inside in
                        if inside { hovered = row.id } else if hovered == row.id { hovered = nil }
                    }
                    .accessibilityAddTraits(bar.selected == index ? .isSelected : [])
            }
        }
        .padding(7)
    }

    private static var wantsNewTab: Bool {
        #if os(macOS)
        NSEvent.modifierFlags.contains(.command)
        #else
        false
        #endif
    }

    private func line(_ row: Suggestion, selected: Bool) -> some View {
        HStack(spacing: 11) {
            icon(row).frame(width: 18, height: 18)
            Text(row.title)
                .font(.system(size: 14, weight: .medium))
                .lineLimit(1)
                .layoutPriority(1)
            if !row.detail.isEmpty, row.source != .tab, row.source != .action {
                Text(row.detail)
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 0)
            if row.source == .tab || row.source == .action {
                Text(row.detail).font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary).fixedSize()
            } else if selected {
                Image(systemName: "return").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 12)
        .frame(height: height)
        .contentShape(.rect)
        .background(.primary.opacity(selected ? 0.1 : hovered == row.id ? 0.05 : 0), in: .rect(cornerRadius: 13, style: .continuous))
    }

    @ViewBuilder
    private func icon(_ row: Suggestion) -> some View {
        switch row.target {
        case .page: SiteIcon(url: row.icon, fallback: row.source == .bookmark ? "bookmark" : "globe")
        case .tab: SiteIcon(url: row.icon, fallback: "square.on.square")
        case .search: Image(systemName: "magnifyingglass").font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary)
        case .action(let action): Image(systemName: action.icon).font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary)
        }
    }
}

/// A site's icon, or a symbol while there is none. Icons already seen show at once.
struct SiteIcon: View {
    let url: URL?
    var fallback = "globe"
    /// Shown instead of the symbol, where there is room to tell sites apart.
    var letter: Character?
    @State private var loaded: (url: URL, image: Image)?

    private static var cache: [URL: Image] = [:]
    private static var missing: Set<URL> = []
    /// Keeps nothing on disk and has no cookies: private windows show icons too.
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        return URLSession(configuration: configuration)
    }()

    var body: some View {
        let image = url.flatMap { url in Self.cache[url] ?? (loaded?.url == url ? loaded?.image : nil) }
        Group {
            if let image {
                image.resizable().interpolation(.high).scaledToFit()
                    .clipShape(.rect(cornerRadius: 4, style: .continuous))
            } else if let letter {
                Text(String(letter).uppercased()).font(.system(size: 24, weight: .semibold, design: .rounded)).foregroundStyle(.secondary)
            } else {
                Image(systemName: fallback).font(.system(size: 13, weight: .medium)).foregroundStyle(.secondary)
            }
        }
        .task(id: url) {
            guard let url, Self.cache[url] == nil, !Self.missing.contains(url) else { return }
            guard let (data, _) = try? await Self.session.data(from: url), let image = Self.image(from: data) else {
                if !Task.isCancelled { Self.missing.insert(url) }
                return
            }
            if Self.cache.count > 500 { Self.cache = [:] }
            Self.cache[url] = image
            loaded = (url, image)
        }
    }

    private static func image(from data: Data) -> Image? {
        #if os(macOS)
        NSImage(data: data).map { Image(nsImage: $0) }
        #else
        UIImage(data: data).map { Image(uiImage: $0) }
        #endif
    }
}
