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
                colors: [
                    Color(red: 0.16, green: 0.20, blue: 0.52), Color(red: 0.42, green: 0.25, blue: 0.70), Color(red: 0.86, green: 0.38, blue: 0.56),
                    Color(red: 0.10, green: 0.45, blue: 0.72), Color(red: 0.55, green: 0.48, blue: 0.92), Color(red: 0.98, green: 0.60, blue: 0.45),
                    Color(red: 0.05, green: 0.28, blue: 0.45), Color(red: 0.20, green: 0.62, blue: 0.75), Color(red: 0.95, green: 0.78, blue: 0.55),
                ]
            )
        }
        .ignoresSafeArea()
    }
}
