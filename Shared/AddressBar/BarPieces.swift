import SwiftUI

/// What the bar shows, most important first. The Mac's bar and the iPhone's both ask this.
enum BarLine: Equatable {
    case typing, finding, status, idle

    static func current(_ model: AppModel) -> BarLine {
        if model.bar.isOpen { return .typing }
        if model.find.isOpen { return .finding }
        return model.status != nil ? .status : .idle
    }
}

/// The bar at rest: where you are, and whether anyone can listen in. Or a short message.
struct SiteLabel: View {
    let model: AppModel

    var body: some View {
        let tab = model.browser.active
        Group {
            if let status = model.status {
                Text(status)
            } else if tab.isBlank {
                Text("Search or enter an address").foregroundStyle(.secondary)
            } else {
                HStack(spacing: 6) {
                    if isExposed(tab) {
                        Text("Not Secure").foregroundStyle(.orange)
                    } else if tab.isSecure, tab.problem == nil {
                        Image(systemName: "lock.fill").font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
                            .accessibilityLabel("Secure")
                    }
                    Text(tab.place)
                    if DevMode.shared.marks(tab.address) { PortBadge(url: tab.address) }
                }
            }
        }
        .font(.system(size: 15, weight: .medium))
        .lineLimit(1)
        .truncationMode(.middle)
        .contentTransition(.interpolate)
        .opensBar(model)
    }

    /// Sent in the open. A page on this computer goes nowhere, so that is fine.
    private func isExposed(_ tab: Tab) -> Bool {
        tab.problem == nil && (tab.address?.scheme == "http" || tab.hasBadCertificate) && !Address.isLocal(tab.address)
    }
}

/// A chip's title and icon, sized to the whole pill. The size sits inside the button's
/// label so a click anywhere on the pill counts, not only on its text.
struct ChipLabel: View {
    let title: String
    let icon: String

    var body: some View {
        Label(title, systemImage: icon)
            .labelStyle(.titleAndIcon)
            .font(.system(size: 13, weight: .medium))
            .padding(.horizontal, 14)
            .frame(height: 34)
            .contentShape(.capsule)
    }
}

extension View {
    /// The bar's text is what VoiceOver finds; there it is the button that opens the bar.
    func opensBar(_ model: AppModel) -> some View {
        self
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityHint("Opens the address bar")
            .accessibilityAction { model.bar.open() }
    }

    /// A small glass action pill around a `ChipLabel`.
    func chip(id: String, in namespace: Namespace.ID) -> some View {
        self
            .buttonStyle(.plain)
            .glassEffect(.readable.interactive(), in: .capsule)
            .glassEffectID(id, in: namespace)
    }

    /// Keeps the rest of the app in step with the page on screen: a new address clears what
    /// belonged to the old one.
    func followsPages(_ model: AppModel) -> some View {
        self
            .onChange(of: model.browser.active.url) { _, _ in
                #if os(macOS)
                if model.card == nil, DevMode.shared.shouldOffer(for: model.browser.active.address) { model.card = .developerMode }
                #endif
                Autofill.shared.tabChanged()
            }
            // Only for a new page: many sites change their address while you scroll or click.
            .onChange(of: model.browser.active.loads) { _, _ in model.find.close() }
            .onChange(of: model.browser.active.id) { _, id in
                Autofill.shared.tabChanged()
                model.find.close()
                // Opened for the tab that was in front; its address isn't this one's.
                if model.bar.tabID != id { model.bar.close() }
            }
    }
}

/// A soft edge at the bottom of the page: the page blurs and fades out under the input.
/// The blur grows in towards the bottom, like iOS's scroll edge effect.
struct BottomFade: View {
    var compact: Bool
    /// The page's own colour down there, so the fade belongs to the page.
    var color: PageColor?
    /// How far the screen goes on under the bar, on an iPhone.
    var below: CGFloat = 0

    var body: some View {
        let tint = color.map { Color(red: $0.red, green: $0.green, blue: $0.blue) } ?? .white
        ZStack {
            Rectangle()
                .fill(.ultraThinMaterial)
                .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black.opacity(0.6), location: 0.5),
                                             .init(color: .black, location: 1)],
                                     startPoint: .top, endPoint: .bottom))
            LinearGradient(stops: [.init(color: tint.opacity(0), location: 0), .init(color: tint.opacity(0.5), location: 0.5),
                                   .init(color: tint.opacity(0.9), location: 1)],
                           startPoint: .top, endPoint: .bottom)
        }
        .environment(\.colorScheme, color?.isDark == true ? .dark : .light)
        .frame(height: (compact ? 92 : 136) + below)
        .allowsHitTesting(false)
        .animation(.promptReshape, value: compact)
        .animation(.easeInOut(duration: 0.35), value: color)
    }
}
