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
            CommandGroup(after: .pasteboard) {
                Button("Copy Link") { model.perform(.copyLink) }
                    .keyboardShortcut("c", modifiers: [.command, .shift])
                    .disabled(!model.canPerform(.copyLink))
            }
            CommandMenu("Bookmarks") {
                Button(model.isBookmarked ? "Remove Bookmark" : "Bookmark This Page") { model.perform(.addBookmark) }
                    .keyboardShortcut("d")
                    .disabled(!model.canPerform(.addBookmark))
            }
            CommandMenu("Go") {
                Button("Open Address…") { model.bar.open() }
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
                Button("Downloads") { model.perform(.downloads) }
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
