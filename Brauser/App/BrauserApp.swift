import SwiftUI

@main
struct BrauserApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            RootView(model: model)
        }
        .windowStyle(.hiddenTitleBar)
        .windowToolbarStyle(.unified(showsTitle: false))
        .commands {
            CommandGroup(after: .appInfo) {
                Button("Check for Updates…") { Updates.shared.check() }
                    .disabled(!Updates.shared.canCheck)
            }
            CommandGroup(replacing: .newItem) {
                Button("New Tab") { model.newTab() }
                    .keyboardShortcut("t")
                Button("Close Tab") { model.browser.closeActiveTab() }
                    .keyboardShortcut("w")
            }
            CommandMenu("Voice") {
                Button(model.live.isVoice ? "Stop Listening" : "Listen") { model.toggleVoice() }
                    .keyboardShortcut(.space, modifiers: .option)
                Button("Type a Command") { model.beginTyping() }
                    .keyboardShortcut("l")
                Button("What Can I Say?") { Task { await model.perform(.help) } }
                    .keyboardShortcut("/")
                Divider()
                Button("OpenAI API Key…") { model.card = .apiKey }
            }
            CommandMenu("Go") {
                Button("Back") { Task { await model.perform(.back) } }
                    .keyboardShortcut("[")
                Button("Forward") { Task { await model.perform(.forward) } }
                    .keyboardShortcut("]")
                Button("Reload") { Task { await model.perform(.reload) } }
                    .keyboardShortcut("r")
                Divider()
                Button(model.showsTabs ? "Hide Tabs" : "Show Tabs") { model.toggleTabs() }
                    .keyboardShortcut("s")
                Button("Downloads") { model.showDownloads() }
                    .keyboardShortcut("l", modifiers: [.command, .option])
                Button("Next Tab") { model.browser.nextTab() }
                    .keyboardShortcut("}", modifiers: [.command, .shift])
                Button("Previous Tab") { model.browser.previousTab() }
                    .keyboardShortcut("{", modifiers: [.command, .shift])
            }
        }

        Settings {
            TabView {
                SwiftUI.Tab("Passwords", systemImage: "key.fill") { PasswordsSettings() }
                SwiftUI.Tab("Updates", systemImage: "arrow.down.circle") { UpdatesSettings() }
            }
        }
    }
}
