import SwiftUI

/// The sites used most, on the start page. They follow the history, so there is nothing to
/// set up; a site you don't want here can be taken off.
struct SiteTiles: View {
    let model: AppModel
    var columns = 6

    var body: some View {
        let _ = History.shared.version
        let sites = History.shared.topSites(columns * 2)
        // Rows rather than a grid: a row that isn't full stays in the middle.
        VStack(spacing: 16) {
            ForEach(Array(stride(from: 0, to: sites.count, by: columns)), id: \.self) { start in
                HStack(alignment: .top, spacing: 10) {
                    ForEach(sites[start..<min(start + columns, sites.count)]) { site in SiteTile(site: site) { model.go(to: site.url) } }
                }
            }
        }
    }
}

private struct SiteTile: View {
    let site: History.Page
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 8) {
                SiteIcon(url: site.icon, letter: name.first)
                    .frame(width: 26, height: 26)
                    .frame(width: 58, height: 58)
                    .background(.white.opacity(hovered ? 0.95 : 0.82), in: .rect(cornerRadius: 17, style: .continuous))
                    .environment(\.colorScheme, .light)
                Text(name)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white.opacity(0.9))
                    .lineLimit(1)
            }
            .frame(width: 92)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .focusable(false)
        .onHover { hovered = $0 }
        .animation(.easeOut(duration: 0.12), value: hovered)
        .contextMenu {
            Button("Remove from Start Page") { History.shared.remove(site: site.url) }
        }
        .help(site.title.isEmpty ? site.text : site.title)
        .accessibilityLabel(name)
    }

    private var name: String {
        guard let host = site.url.host() else { return site.text }
        let short = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        return site.url.port.map { "\(short):\($0)" } ?? short
    }
}
