import SwiftUI

/// What a blank tab shows: slowly moving color under glass, and a few things to try.
struct StartPage: View {
    let model: AppModel

    private let suggestions = [
        ("Open Wikipedia", "book.closed"),
        ("Search for the weather today", "cloud.sun"),
        ("Search YouTube for lofi beats", "play.rectangle"),
        ("What can I say?", "sparkles"),
    ]

    var body: some View {
        ZStack {
            AnimatedBackdrop()
            VStack(spacing: 28) {
                Text("Where to?")
                    .font(.system(size: 64, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.92))
                    .shadow(color: .black.opacity(0.15), radius: 20, y: 6)
                GlassEffectContainer(spacing: 10) {
                    HStack(spacing: 10) {
                        ForEach(suggestions, id: \.0) { title, icon in
                            Button {
                                Task { await model.handle(title) }
                            } label: {
                                Label(title, systemImage: icon)
                                    .font(.system(size: 13, weight: .medium))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 4)
                            }
                            .buttonStyle(.glass)
                        }
                    }
                }
            }
            .offset(y: -40)
        }
    }
}

/// A slow mesh gradient, so the glass has something to refract.
struct AnimatedBackdrop: View {
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30)) { context in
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
