import SwiftUI
import WebKit

/// What a sheet can show.
enum MobileSheet: String, Identifiable {
    case tabs, passwords
    var id: String { rawValue }
}

/// The page, edge to edge, with the input bar floating over its bottom.
struct MobileRootView: View {
    @Bindable var model: AppModel
    @State private var sheet: MobileSheet?
    @State private var keyboardUp = false

    /// Room kept free under the end of a page, so a site's footer clears the input bar.
    static let bottomSpace: CGFloat = 76

    var body: some View {
        let tab = model.browser.active
        ZStack(alignment: .bottom) {
            Group {
                if tab.isBlank {
                    MobileStartPage(model: model)
                } else {
                    WebView(tab.page)
                        .webViewBackForwardNavigationGestures(.enabled)
                        // The page blurs and fades into its own colour under the input.
                        // Saved passwords and passkeys under the sign-in field that has focus. The
                        // page counts its coordinates from under the status bar, which is where this
                        // overlay starts too; it only reaches further down, to the screen's bottom.
                        .overlay(alignment: .topLeading) {
                            AutofillMenuView(tabID: tab.id).ignoresSafeArea(.container, edges: .bottom)
                        }
                        // On iOS the web view already runs edge to edge and keeps its content clear
                        // of the safe area. Widening that area at the bottom makes a page's end
                        // (a site's footer) scroll clear of the input bar too.
                        .safeAreaPadding(.bottom, Self.bottomSpace)
                }
            }
            .id(tab.id)
            .transition(.opacity)

            // The page blurs and fades into its own colour under the input, down to the very
            // bottom of the screen.
            if !tab.isBlank {
                BottomFade(compact: tab.isScrolledDown, color: tab.bottomColor)
                    .ignoresSafeArea(.container, edges: .bottom)
                    .opacity(typingInPage ? 0 : 1)
            }

            // A tap on the page while typing puts the keyboard away.
            if model.phase == .typing {
                Color.black.opacity(0.001)
                    .ignoresSafeArea()
                    .onTapGesture { model.endTyping() }
            }

            // While the keyboard is up for a field on the page, the bar would sit on top of
            // what is being typed into, so it steps aside.
            MobilePrompt(model: model, sheet: $sheet)
                .opacity(typingInPage ? 0 : 1)
                .allowsHitTesting(!typingInPage)
                .animation(.easeOut(duration: 0.2), value: typingInPage)
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in keyboardUp = true }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in keyboardUp = false }
        // The page scrolls under the status bar, so the clock needs something behind it.
        .overlay(alignment: .top) {
            if !tab.isBlank {
                Color.clear
                    .frame(height: 0)
                    .background(.regularMaterial, ignoresSafeAreaEdges: .top)
            }
        }
        // Behind the status bar: the site's own colour when it names one.
        .background((tab.isBlank ? Color.black : tab.page.themeColor ?? Color(.systemBackground)).ignoresSafeArea())
        .followsPages(model)
        .sheet(item: $sheet) { which in
            switch which {
            case .tabs: MobileTabs(model: model)
            case .passwords: MobilePasswords()
            }
        }
        .onChange(of: Autofill.shared.showPasswords) { _, wanted in
            guard wanted else { return }
            Autofill.shared.showPasswords = false
            sheet = .passwords
        }
        .animation(.easeInOut(duration: 0.25), value: tab.id)
        .animation(.easeInOut(duration: 0.25), value: tab.isBlank)
    }
}

private extension MobileRootView {
    /// The keyboard is showing and it isn't for Brauser's own input or one of its cards.
    var typingInPage: Bool {
        keyboardUp && model.phase != .typing && model.card == nil
    }
}

/// What a blank tab shows: the same slow colour as on the Mac, and a few things to try.
struct MobileStartPage: View {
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
            VStack(spacing: 24) {
                Text("Where to?")
                    .font(.system(size: 44, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.92))
                    .shadow(color: .black.opacity(0.15), radius: 20, y: 6)
                GlassEffectContainer(spacing: 10) {
                    VStack(spacing: 10) {
                        ForEach(suggestions, id: \.0) { title, icon in
                            Button {
                                Task { await model.handle(title) }
                            } label: {
                                Label(title, systemImage: icon)
                                    .font(.system(size: 15, weight: .medium))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 5)
                            }
                            .buttonStyle(.glass)
                        }
                    }
                }
            }
            .offset(y: -50)
        }
    }
}
