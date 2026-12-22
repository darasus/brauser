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
            CommandMenu("Go") {
                Button("Open Address…") { model.beginTyping() }
                    .keyboardShortcut("l")
                Divider()
                Button("Back") { model.browser.active.goBack() }
                    .keyboardShortcut("[")
                Button("Forward") { model.browser.active.goForward() }
                    .keyboardShortcut("]")
                Button("Reload") { model.browser.active.reload() }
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
