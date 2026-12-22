import SwiftUI

/// Something a page, or WebKit on its behalf, needs an answer to before it goes on.
struct PageQuestion: Identifiable {
    enum Kind: Equatable {
        case alert(String)
        case confirm(String)
        case prompt(String, initial: String)
        /// The site itself asks for a name and password (HTTP authentication).
        case signIn(retry: Bool)
        case capture(camera: Bool, microphone: Bool)
        /// A link to another app, such as zoom: or a phone number.
        case openApp(String)
    }

    enum Answer: Equatable {
        case yes, no
        /// Nobody answered: the page went away, or Escape.
        case dismissed
        case text(String)
        case login(name: String, password: String)
    }

    let id = UUID()
    let kind: Kind
    /// The site that asks, from WebKit rather than from the page.
    let site: String
    let reply: (Answer) -> Void
}

/// The question, in the glass card above the address bar.
struct PageQuestionCard: View {
    let question: PageQuestion
    let tab: Tab

    @State private var text = ""
    @State private var password = ""
    @FocusState private var focused: Bool

    private var site: String { question.site.isEmpty ? "This page" : question.site }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            switch question.kind {
            case .alert(let message):
                heading("\(site) says", "bubble.left.fill", message)
                buttons(no: nil, yes: "OK")
            case .confirm(let message):
                heading("\(site) asks", "questionmark.bubble.fill", message)
                buttons(no: "Cancel", yes: "OK")
            case .prompt(let message, _):
                heading("\(site) asks", "questionmark.bubble.fill", message)
                field { TextField("", text: $text).focused($focused).onSubmit { finish(.text(text)) } }
                buttons(no: "Cancel", yes: "OK", answer: .text(text))
            case .signIn(let retry):
                heading("Sign in to \(site)", "person.badge.key.fill",
                        retry ? "That name or password wasn't right. Try again." : "The site asks for a name and password.")
                field { TextField("Name", text: $text).focused($focused) }
                field { SecureField("Password", text: $password).onSubmit { finish(login) } }
                buttons(no: "Cancel", yes: "Sign In", answer: login)
            case .capture(let camera, let microphone):
                let what = camera && microphone ? "camera and microphone" : camera ? "camera" : "microphone"
                heading("Let \(site) use your \(what)?", camera ? "video.fill" : "mic.fill",
                        "Until you quit Brauser. You can stop it by closing the tab.")
                buttons(no: "Don't Allow", yes: "Allow", escapes: false)
            case .openApp(let app):
                heading("Open \(app)?", "arrow.up.forward.app.fill", "\(site) wants to open a link in \(app).")
                buttons(no: "Cancel", yes: "Open")
            }
        }
        .padding(20)
        .onAppear {
            if case .prompt(_, let initial) = question.kind { text = initial }
            focused = true
        }
    }

    private var login: PageQuestion.Answer { .login(name: text, password: password) }

    private func finish(_ answer: PageQuestion.Answer) { tab.answer(question, answer) }

    @ViewBuilder
    private func heading(_ title: String, _ icon: String, _ detail: String) -> some View {
        Label(title, systemImage: icon)
            .font(.system(size: 15, weight: .semibold))
            .lineLimit(2)
        if !detail.isEmpty {
            // A page can send any amount of text.
            ScrollView {
                Text(detail.prefix(4000))
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(maxHeight: 180)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func field(@ViewBuilder _ content: () -> some View) -> some View {
        content()
            .textFieldStyle(.plain)
            .font(.system(size: 14))
            .padding(.horizontal, 14)
            .frame(height: 36)
            .background(.primary.opacity(0.07), in: .capsule)
            #if os(iOS)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            #endif
    }

    /// `escapes` is false when saying no is remembered: Escape then only puts the question away.
    private func buttons(no: String?, yes: String, answer: PageQuestion.Answer = .yes, escapes: Bool = true) -> some View {
        HStack {
            Spacer()
            if let no {
                Button(no) { finish(.no) }.keyboardShortcut(escapes ? .cancelAction : nil)
            }
            Button(yes) { finish(answer) }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.glassProminent)
        }
        .buttonStyle(.glass)
    }
}
