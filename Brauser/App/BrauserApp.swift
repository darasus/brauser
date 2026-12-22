import SwiftUI

@main
struct BrauserApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate

    var body: some Scene {
        // The browser windows are made in Windows.swift.
        Settings {
            TabView {
                SwiftUI.Tab("General", systemImage: "gearshape") { GeneralSettings() }
                SwiftUI.Tab("Passwords", systemImage: "key.fill") { PasswordsSettings() }
                SwiftUI.Tab("Developer", systemImage: "hammer.fill") { DeveloperSettings() }
                SwiftUI.Tab("Updates", systemImage: "arrow.down.circle") { UpdatesSettings() }
            }
        }
        .commands { BrowserCommands() }
    }
}
