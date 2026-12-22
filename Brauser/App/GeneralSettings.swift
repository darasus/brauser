import SwiftUI

/// Settings › General.
struct GeneralSettings: View {
    @AppStorage(SearchEngine.key) private var engine = SearchEngine.google.rawValue
    @AppStorage(SearchSuggestions.key) private var suggests = true
    @AppStorage(Session.restoresKey) private var restores = true
    @State private var isDefault = DefaultBrowser.isBrauser
    @State private var message: String?

    var body: some View {
        Form {
            Section {
                LabeledContent("Default browser") {
                    if isDefault {
                        Label("Brauser", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    } else {
                        Button("Make Brauser the Default") {
                            Task {
                                await DefaultBrowser.makeBrauser()
                                isDefault = DefaultBrowser.isBrauser
                            }
                        }
                    }
                }
                Picker("When Brauser starts", selection: $restores) {
                    Text("Open the windows of last time").tag(true)
                    Text("Open the start page").tag(false)
                }
            }
            Section {
                Picker("Search with", selection: $engine) {
                    ForEach(SearchEngine.allCases, id: \.rawValue) { Text($0.name).tag($0.rawValue) }
                }
                Toggle(isOn: $suggests) {
                    Text("Search suggestions")
                    Text("Sends what you type to the search engine, except addresses and in private windows.")
                }
            }
            Section {
                LabeledContent("Bookmarks") {
                    Menu("Import…") {
                        Button("From Chrome…") { importBookmarks(in: "Google/Chrome/Default") }
                        Button("From Safari or Another Browser…") { importBookmarks(in: nil) }
                    }
                    .fixedSize()
                }
                if let message { Text(message).foregroundStyle(.secondary) }
            }
        }
        .formStyle(.grouped)
        .frame(width: 620, height: 460)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in isDefault = DefaultBrowser.isBrauser }
    }

    private func importBookmarks(in folder: String?) {
        let panel = NSOpenPanel()
        if let folder {
            panel.message = "Choose the file named “Bookmarks”."
            // The real home folder: this app's own is inside its sandbox.
            let home = getpwuid(getuid()).flatMap { String(validatingCString: $0.pointee.pw_dir) } ?? NSHomeDirectory()
            panel.directoryURL = URL(filePath: home).appending(path: "Library/Application Support/\(folder)")
        } else {
            panel.message = "In the other browser, export the bookmarks to a file first (Safari: File › Export). Then choose that file."
        }
        panel.begin { answer in
            guard answer == .OK, let file = panel.url else { return }
            do {
                let found = try BookmarkImport.read(Data(contentsOf: file))
                let new = Bookmarks.shared.add(found)
                message = new == 0 ? "You already have all \(found.count) of these bookmarks." : "\(new) \(new == 1 ? "bookmark" : "bookmarks") imported."
            } catch {
                message = error.localizedDescription
            }
        }
    }
}

/// Which app opens links from other apps.
enum DefaultBrowser {
    static var isBrauser: Bool {
        guard let app = NSWorkspace.shared.urlForApplication(toOpen: URL(string: "https://example.com")!) else { return false }
        return Bundle(url: app)?.bundleIdentifier == Bundle.main.bundleIdentifier
    }

    /// macOS asks the person to confirm. If it won't let us ask, its own settings are the way.
    static func makeBrauser() async {
        do {
            try await NSWorkspace.shared.setDefaultApplication(at: Bundle.main.bundleURL, toOpenURLsWithScheme: "http")
        } catch let error as CocoaError where error.code == .userCancelled {
            return
        } catch {
            if !isBrauser { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Desktop-Settings.extension")!) }
        }
    }
}
