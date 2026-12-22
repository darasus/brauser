import SwiftUI

/// What a blank tab shows: slowly moving colour and the sites used most.
struct StartPage: View {
    let model: AppModel

    var body: some View {
        ZStack {
            if model.isPrivate {
                Color(white: 0.09).ignoresSafeArea()
                VStack(spacing: 12) {
                    Image(systemName: "eyeglasses").font(.system(size: 40, weight: .medium))
                    Text("Private Window").font(.system(size: 34, weight: .semibold, design: .rounded))
                    Text("Brauser forgets the pages, searches and sign-ins of this window when you close it. Sites and your network still see your visits.")
                        .font(.system(size: 14))
                        .foregroundStyle(.white.opacity(0.65))
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 400)
                }
                .foregroundStyle(.white.opacity(0.9))
                .padding(.horizontal, 24)
                .offset(y: -40)
            } else {
                AnimatedBackdrop()
                VStack(spacing: 40) {
                    Text("Where to?")
                        .font(.system(size: 56, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white.opacity(0.92))
                        .shadow(color: .black.opacity(0.15), radius: 20, y: 6)
                    SiteTiles(model: model, columns: columns)
                    #if os(macOS)
                    if DevMode.shared.isOn { LocalServerTiles(model: model) }
                    #endif
                }
                .offset(y: -40)
            }
        }
    }

    private var columns: Int {
        #if os(macOS)
        6
        #else
        UIDevice.current.userInterfaceIdiom == .pad ? 6 : 3
        #endif
    }
}

/// A slow mesh gradient, so the glass has something to refract.
struct AnimatedBackdrop: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            MeshGradient(
                width: 3, height: 3,
                points: [
                    [0, 0], [0.5, 0], [1, 0],
                    [0, 0.5],
                    [Float(0.5 + 0.18 * sin(t * 0.21)), Float(0.5 + 0.16 * cos(t * 0.17))],
                    [1, 0.5],
                    [0, 1], [Float(0.5 + 0.2 * sin(t * 0.13)), 1], [1, 1],
                ],
                colors: Backdrop.colors
            )
        }
        .ignoresSafeArea()
    }
}

/// Brauser's own colours: the start page and the frame around pages. Muted blue-greys with a
/// little warmth in one corner, so it reads as a calm surface rather than a poster.
enum Backdrop {
    static let colors: [Color] = [
        Color(red: 0.20, green: 0.22, blue: 0.33), Color(red: 0.36, green: 0.33, blue: 0.47), Color(red: 0.62, green: 0.50, blue: 0.56),
        Color(red: 0.25, green: 0.38, blue: 0.48), Color(red: 0.50, green: 0.50, blue: 0.64), Color(red: 0.74, green: 0.64, blue: 0.60),
        Color(red: 0.16, green: 0.25, blue: 0.32), Color(red: 0.37, green: 0.51, blue: 0.56), Color(red: 0.78, green: 0.73, blue: 0.67),
    ]
}
