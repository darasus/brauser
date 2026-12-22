import SwiftUI

/// What the bar shows, most important first. The Mac's capsule and the iPhone's bar both ask this.
enum PromptLine: Equatable {
    case typing, status, idle

    static func current(_ model: AppModel) -> PromptLine {
        if model.phase == .typing { return .typing }
        return model.status != nil ? .status : .idle
    }
}

/// A short message in the bar, such as "Link copied".
struct PromptStatus: View {
    let model: AppModel

    var body: some View {
        Text(model.status ?? "")
            .font(.system(size: 15, weight: .medium))
            .lineLimit(1)
            .contentTransition(.interpolate)
    }
}

/// What the empty input says.
struct PromptPlaceholder: View {
    var body: some View {
        Text("Search or enter an address")
            .font(.system(size: 15, weight: .medium))
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .allowsHitTesting(false)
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
            .onChange(of: model.browser.active.page.url) { _, _ in
                model.browser.active.isScrolledDown = false
                Autofill.shared.tabChanged()
            }
            .onChange(of: model.browser.active.id) { _, _ in Autofill.shared.tabChanged() }
    }
}

/// A soft edge at the bottom of the page: the page blurs and fades out under the input.
/// The blur grows in towards the bottom, like iOS's scroll edge effect.
struct BottomFade: View {
    var compact: Bool
    /// The page's own colour down there, so the fade belongs to the page.
    var color: PageColor?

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
        .frame(height: compact ? 92 : 136)
        .allowsHitTesting(false)
        .animation(.promptReshape, value: compact)
        .animation(.easeInOut(duration: 0.35), value: color)
    }
}
