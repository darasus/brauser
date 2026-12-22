import SwiftUI

/// The menus. They act on the window used last.
struct BrowserCommands: Commands {
    private let windows = Windows.shared
    private var model: AppModel? { windows.front }

    var body: some Commands {
        let tab = model?.browser.active
        let isEmpty = tab?.isBlank ?? true

        CommandGroup(after: .appInfo) {
            Button("Check for Updates…") { Updates.shared.check() }
                .disabled(!Updates.shared.canCheck)
            Button("Clear Browsing Data…") {
                if model == nil { windows.newWindow() }
                windows.front?.perform(.clearData)
            }
        }
        CommandGroup(replacing: .newItem) {
            Button("New Tab") { if let model { model.newTab() } else { windows.newWindow() } }
                .keyboardShortcut("t")
            Button("New Window") { windows.newWindow() }
                .keyboardShortcut("n")
            Button("New Private Window") { AppModel.openWindow?(AppModel(isPrivate: true), nil) }
                .keyboardShortcut("n", modifiers: [.command, .shift])
            item(.reopenTab).keyboardShortcut("t", modifiers: [.command, .shift])
            Button("Open File…") {
                if model == nil { windows.newWindow() }
                windows.front?.perform(.openFile)
            }
            .keyboardShortcut("o")
            Divider()
            Button("Close Tab") {
                // Settings and other windows close as a whole.
                if windows.isFrontKey { model?.perform(.closeTab) } else { NSApp.keyWindow?.performClose(nil) }
            }
            .keyboardShortcut("w")
            Button("Close Window") { NSApp.keyWindow?.performClose(nil) }
                .keyboardShortcut("w", modifiers: [.command, .shift])
        }
        CommandGroup(replacing: .printItem) {
            item(.exportPDF, "Export as PDF…")
            item(.printPage, "Print…").keyboardShortcut("p")
        }
        CommandGroup(replacing: .textEditing) {
            item(.find, "Find on Page…").keyboardShortcut("f")
            Button("Find Next") { model?.find.next() }
                .keyboardShortcut("g")
                .disabled(model?.canPerform(.find) != true)
            Button("Find Previous") { model?.find.previous() }
                .keyboardShortcut("g", modifiers: [.command, .shift])
                .disabled(model?.canPerform(.find) != true)
        }
        CommandGroup(after: .pasteboard) {
            item(.copyLink).keyboardShortcut("c", modifiers: [.command, .shift])
        }
        CommandGroup(before: .toolbar) {
            Button(model?.showsTabs == true ? "Hide Tabs" : "Show Tabs") { model?.toggleTabs() }
                .keyboardShortcut("s")
                .disabled(model == nil)
            Divider()
            Button("Reload") { tab?.reload() }
                .keyboardShortcut("r")
                .disabled(isEmpty)
            Button("Stop") { tab?.stop() }
                .keyboardShortcut(".")
                .disabled(tab?.isLoading != true)
            Divider()
            Button("Actual Size") { model?.zoom(0) }
                .keyboardShortcut("0")
                .disabled(isEmpty)
            Button("Zoom In") { model?.zoom(1) }
                .keyboardShortcut("+")
                .disabled(isEmpty)
            Button("Zoom Out") { model?.zoom(-1) }
                .keyboardShortcut("-")
                .disabled(isEmpty)
            Divider()
        }
        CommandMenu("Go") {
            Button("Open Address…") { if let model { model.bar.open() } else { windows.newWindow() } }
                .keyboardShortcut("l")
            Divider()
            Button("Back") { tab?.goBack() }
                .keyboardShortcut("[")
                .disabled(isEmpty)
            Button("Forward") { tab?.goForward() }
                .keyboardShortcut("]")
                .disabled(tab?.canGoForward != true)
            Divider()
            item(.history).keyboardShortcut("y")
            item(.downloads).keyboardShortcut("l", modifiers: [.command, .option])
        }
        CommandMenu("Bookmarks") {
            Button(model?.isBookmarked == true ? "Remove Bookmark" : "Bookmark This Page") { model?.perform(.addBookmark) }
                .keyboardShortcut("d")
                .disabled(model?.canPerform(.addBookmark) != true)
            Button("Show Bookmarks") { model?.perform(.bookmarks) }
                .keyboardShortcut("b", modifiers: [.command, .option])
                .disabled(model == nil)
            Divider()
            ForEach(Bookmarks.shared.items.filter { $0.folder.isEmpty }.suffix(25).reversed()) { bookmark($0) }
            ForEach(Bookmarks.shared.folders.prefix(25), id: \.self) { folder in
                Menu(folder) {
                    ForEach(Bookmarks.shared.items.filter { $0.folder == folder }.prefix(50)) { bookmark($0) }
                }
            }
        }
        if DevMode.shared.isOn {
            CommandMenu("Develop") { DevelopMenu(model: model) }
        }
        CommandGroup(before: .windowArrangement) {
            Button("Next Tab") { model?.browser.nextTab() }
                .keyboardShortcut(.tab, modifiers: .control)
                .disabled(model == nil)
            Button("Previous Tab") { model?.browser.previousTab() }
                .keyboardShortcut(.tab, modifiers: [.control, .shift])
                .disabled(model == nil)
            Button(tab?.pin == nil ? "Pin Tab" : "Unpin Tab") {
                guard let model, let tab else { return }
                if tab.pin == nil { model.perform(.pinTab) } else { model.browser.unpin(tab) }
            }
            .disabled(isEmpty || model?.isPrivate == true)
            item(.moveTabToWindow)
            Divider()
        }
    }

    private func item(_ action: BrowserAction, _ title: String? = nil) -> some View {
        Button(title ?? action.title) { model?.perform(action) }
            .disabled(model?.canPerform(action) != true)
    }

    private func bookmark(_ bookmark: Bookmark) -> some View {
        Button(bookmark.title) {
            if model == nil { windows.newWindow() }
            windows.front?.open(bookmark.url, inNewTab: NSEvent.modifierFlags.contains(.command))
        }
    }
}
