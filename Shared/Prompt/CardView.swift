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
                header("Talk to it like a person", systemImage: "sparkles")
                Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 8) {
                    helpRow("Go", "“open the verge”, “go back”, “search youtube for lofi”")
                    helpRow("Do", "“click the second result”, “type my address into the search box and go”")
                    helpRow("Ask", "“what's this page about?”, “what do you see?”, “is this cheaper than on amazon?”")
                    helpRow("Page", "“scroll to the reviews”, “zoom in”, “pause the video”, “show numbers”")
                    helpRow("Tabs", "“open wikipedia in a new tab”, “back to the github tab”")
                }
                Text(Self.howToStart)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                HStack {
                    Spacer()
                    Button("Done") { model.dismissCard() }.buttonStyle(.glass)
                }

            case .apiKey:
                APIKeyForm(model: model)

            case .downloads:
                header("Downloads", systemImage: "arrow.down.circle")
                DownloadsList(model: model)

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

    private static var howToStart: String {
        #if os(macOS)
        "It acts silently and only speaks when you ask it something. The microphone button or ⌥ Space starts and stops listening · ⌘ L to type · Esc to stop."
        #else
        "It acts silently and only speaks when you ask it something. The microphone button starts listening, and the red stop button ends it."
        #endif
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

/// Asks once for the OpenAI API key and keeps it in the keychain.
private struct APIKeyForm: View {
    let model: AppModel
    @State private var key = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Connect OpenAI voice", systemImage: "key.fill")
                .font(.system(size: 15, weight: .semibold))
            Text("Paste an OpenAI API key. It's stored privately on this \(Device.name) and only sent to OpenAI.")
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
            SecureField("sk-…", text: $key)
                .textFieldStyle(.plain)
                .font(.system(size: 14, design: .monospaced))
                .padding(.horizontal, 14)
                .frame(height: 38)
                .glassEffect(.regular, in: .capsule)
                .focused($focused)
                .onSubmit { model.saveAPIKey(key) }
            HStack {
                if model.hasAPIKey {
                    Button("Remove saved key") {
                        APIKeyStore.delete()
                        model.live.stop()
                        model.dismissCard()
                    }
                }
                Spacer()
                Button("Cancel") { model.dismissCard() }
                Button("Save") { model.saveAPIKey(key) }
                    .buttonStyle(.glassProminent)
                    .disabled(key.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .buttonStyle(.glass)
        }
        .onAppear { focused = true }
    }
}
