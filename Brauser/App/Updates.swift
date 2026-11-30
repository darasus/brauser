import Combine
import Sparkle
import SwiftUI

/// Keeps Brauser up to date with Sparkle. It looks at the feed on GitHub Releases shortly
/// after launch and every four hours, downloads a new version in the background, and
/// installs it when the app quits or when you say so.
///
/// A copy built from source has nothing to update to, so there it is unavailable.
@Observable
final class Updates {
    static let shared = Updates()

    /// Why this copy can't update itself; nil when it can.
    let unavailable: String?
    /// False while a check or an update is already under way.
    private(set) var canCheck = false

    @ObservationIgnored private let controller: SPUStandardUpdaterController?
    @ObservationIgnored private var watching: AnyCancellable?

    var updater: SPUUpdater? { controller?.updater }

    var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    }

    private init() {
        #if DEBUG
        unavailable = "This copy was built from source, so it doesn't update itself."
        #else
        let key = Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") as? String ?? ""
        let feed = Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") as? String ?? ""
        unavailable = key.isEmpty || feed.isEmpty ? "This build has no update feed, so it can't update itself." : nil
        #endif
        guard unavailable == nil else {
            controller = nil
            return
        }
        let controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
        self.controller = controller
        watching = controller.updater.publisher(for: \.canCheckForUpdates).sink { [weak self] can in
            self?.canCheck = can
        }
    }

    /// Looks for a new version now and says what it found.
    func check() {
        controller?.checkForUpdates(nil)
    }
}

/// Settings › Updates.
struct UpdatesSettings: View {
    private let updates = Updates.shared
    @State private var checks = Updates.shared.updater?.automaticallyChecksForUpdates ?? false
    @State private var downloads = Updates.shared.updater?.automaticallyDownloadsUpdates ?? false

    var body: some View {
        Form {
            LabeledContent("Version", value: updates.version)
            if let reason = updates.unavailable {
                Text(reason).foregroundStyle(.secondary)
            } else {
                // Sparkle keeps both choices; they are only written when changed here.
                Toggle("Check for updates automatically", isOn: $checks)
                    .onChange(of: checks) { _, on in updates.updater?.automaticallyChecksForUpdates = on }
                Toggle("Download and install updates automatically", isOn: $downloads)
                    .disabled(!checks)
                    .onChange(of: downloads) { _, on in updates.updater?.automaticallyDownloadsUpdates = on }
                Button("Check for Updates…") { updates.check() }
                    .disabled(!updates.canCheck)
            }
        }
        .formStyle(.grouped)
        .frame(width: 620, height: 460)
    }
}
