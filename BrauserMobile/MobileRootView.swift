import SwiftUI
import WebKit

/// What a sheet can show.
enum MobileSheet: String, Identifiable {
    case tabs, library, passwords
    var id: String { rawValue }
}

/// The page, edge to edge, with the input bar floating over its bottom.
struct MobileRootView: View {
    @Bindable var model: AppModel
    @State private var sheet: MobileSheet?
    @State private var keyboardUp = false
    @Environment(\.colorScheme) private var scheme

    /// Room kept free under the end of a page, so a site's footer clears the input bar.
    static let bottomSpace: CGFloat = 76

    var body: some View {
        let tab = model.browser.active
        ZStack(alignment: .bottom) {
            Group {
                if tab.isBlank {
                    StartPage(model: model)
                } else if let page = tab.webView {
                    PageView(webView: page, bottomSpace: Self.bottomSpace)
                        .ignoresSafeArea()
                        // Saved passwords and passkeys under the sign-in field that has focus, in
                        // the page's own coordinates.
                        .overlay(alignment: .topLeading) {
                            AutofillMenuView(tabID: tab.id).ignoresSafeArea(.container, edges: .bottom)
                        }
                        .overlay {
                            if let problem = tab.problem {
                                PageProblemView(problem: problem, tab: tab).ignoresSafeArea().transition(.opacity)
                            }
                        }
                }
            }
            .id(tab.id)
            .transition(.opacity)

            // The page blurs and fades into its own colour under the input, down to the very
            // bottom of the screen.
            if !tab.isBlank {
                BottomFade(compact: tab.isScrolledDown, color: tab.bottomColor, below: 34)
                    .frame(maxHeight: .infinity, alignment: .bottom)
                    .ignoresSafeArea(.container, edges: .bottom)
                    .opacity(typingInPage ? 0 : 1)
            }

            // A tap on the page while typing puts the keyboard away.
            if model.bar.isOpen {
                Color.black.opacity(0.001)
                    .ignoresSafeArea()
                    .onTapGesture { model.bar.close() }
            }

            // While the keyboard is up for a field on the page, the bar would sit on top of
            // what is being typed into, so it steps aside.
            MobileBar(model: model, sheet: $sheet)
                .opacity(typingInPage ? 0 : 1)
                .allowsHitTesting(!typingInPage)
                .animation(.easeOut(duration: 0.2), value: typingInPage)
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in keyboardUp = true }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in keyboardUp = false }
        // The page scrolls under the status bar, so the clock needs something behind it: the
        // page's own colour, or frosted glass where the clock couldn't be read on that.
        .overlay(alignment: .top) {
            if !tab.isBlank {
                let strip = Color.clear.frame(height: 0)
                if tab.problem == nil, let color = tab.topColor, color.isDark == (scheme == .dark) {
                    strip.background(Color(red: color.red, green: color.green, blue: color.blue), ignoresSafeAreaEdges: .top)
                } else {
                    strip.background(.regularMaterial, ignoresSafeAreaEdges: .top)
                }
            }
        }
        // Behind the status bar: the site's own colour when it names one.
        .background((tab.isBlank ? Color.black : tab.themeColor ?? Color(.systemBackground)).ignoresSafeArea())
        .followsPages(model)
        .sheet(item: $sheet) { which in
            switch which {
            case .tabs: MobileTabs(model: model)
            case .library: MobileLibrary(model: model)
            case .passwords: MobilePasswords()
            }
        }
        .onChange(of: model.library) { _, section in if section != nil { sheet = .library } }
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
        keyboardUp && !model.bar.isOpen && model.card == nil && model.browser.active.questions.isEmpty
            && Autofill.shared.choice(for: model.browser) == nil
    }
}
