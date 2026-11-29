import SwiftUI

/// The content of the glass card above the prompt.
struct CardView: View {
    let card: Card
    let model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            switch card {
            case .summary(let title, let text):
                header(title, systemImage: "text.alignleft")
                ScrollView {
                    Text(text)
                        .font(.system(size: 14))
                        .lineSpacing(3)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                }
                .frame(maxHeight: 260)
                HStack {
                    Button("Read aloud", systemImage: "speaker.wave.2.fill") {
                        Task { await model.perform(.readAloud) }
                    }
                    Spacer()
                    Button("Done") { model.dismissCard() }
                }
                .buttonStyle(.glass)

            case .confirm(let question):
                header(question, systemImage: "hand.raised.fill")
                Text("Say “yes” or “no”.")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                HStack {
                    Button("No") { model.cancelPending() }
                        .keyboardShortcut(.cancelAction)
                    Spacer()
                    Button("Yes") { model.confirmPending() }
                        .keyboardShortcut(.defaultAction)
                        .buttonStyle(.glassProminent)
                }
                .buttonStyle(.glass)

            case .help:
                header("Things you can say", systemImage: "sparkles")
                Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 8) {
                    helpRow("Go", "“open github”, “back”, “reload”, “home”")
                    helpRow("Search", "“search for pasta recipes”, “search youtube for lofi”")
                    helpRow("Scroll", "“scroll down a bit”, “scroll to the top”, “scroll to reviews”")
                    helpRow("Click", "“click sign in”, “show numbers” then “seven”")
                    helpRow("Type", "“type hello into search”, “submit”")
                    helpRow("Read", "“summarize this page”, “read it aloud”, “stop reading”")
                    helpRow("Tabs", "“new tab with wikipedia”, “switch to github tab”, “close tab”")
                    helpRow("Page", "“find pricing”, “zoom in”, “pause video”")
                }
                Text("⌥ Space to talk · ⌘ L to type · Esc to cancel")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                HStack {
                    Spacer()
                    Button("Done") { model.dismissCard() }.buttonStyle(.glass)
                }

            case .notice(let text):
                header(text, systemImage: "info.circle.fill")
                HStack {
                    Spacer()
                    Button("OK") { model.dismissCard() }.buttonStyle(.glass)
                }
            }
        }
        .padding(20)
    }

    private func header(_ text: String, systemImage: String) -> some View {
        Label(text, systemImage: systemImage)
            .font(.system(size: 15, weight: .semibold))
            .lineLimit(2)
    }

    private func helpRow(_ title: String, _ examples: String) -> some View {
        GridRow {
            Text(title).font(.system(size: 13, weight: .semibold))
            Text(examples).font(.system(size: 13)).foregroundStyle(.secondary)
        }
    }
}
