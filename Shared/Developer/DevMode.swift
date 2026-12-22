import Foundation
import Observation
import SwiftUI

/// Developer Mode: off until someone asks for it, and then everything for people who build
/// websites is there. Pages on this computer stand out, so nobody mistakes them for the real site.
@Observable
final class DevMode {
    static let shared = DevMode()
    static let key = "developerMode"
    private static let offeredKey = "developerModeOffered"

    /// The colour of everything on localhost.
    static let color = Color(red: 1, green: 0.55, blue: 0.1)

    @ObservationIgnored private let defaults: UserDefaults

    var isOn: Bool {
        didSet {
            guard isOn != oldValue else { return }
            defaults.set(isOn, forKey: Self.key)
            defaults.set(true, forKey: Self.offeredKey)
            PageSetup.loadScripts()
            for window in Session.shared.windows {
                for tab in window.browser.tabs { tab.developerModeChanged() }
            }
        }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        isOn = defaults.bool(forKey: Self.key)
    }

    /// Whether this address gets the localhost colour.
    func marks(_ url: URL?) -> Bool { isOn && Address.isLocal(url) }

    /// True once: the first time a page on this computer opens with the mode off.
    func shouldOffer(for url: URL?) -> Bool {
        guard !isOn, Address.isLocal(url), !defaults.bool(forKey: Self.offeredKey) else { return false }
        defaults.set(true, forKey: Self.offeredKey)
        return true
    }
}

/// Which server on this computer: ":3000".
struct PortBadge: View {
    let url: URL?
    var size: CGFloat = 12

    var body: some View {
        if let port = url?.port {
            Text(verbatim: ":\(port)")
                .font(.system(size: size, weight: .bold, design: .monospaced))
                .foregroundStyle(.black.opacity(0.85))
                .padding(.horizontal, size * 0.5)
                .padding(.vertical, size * 0.14)
                .background(DevMode.color, in: .capsule)
                .fixedSize()
                .accessibilityLabel("Port \(port)")
        }
    }
}

/// Asked once, on the first visit to a page on this computer.
struct DevModeOffer: View {
    let model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: "hammer.fill").foregroundStyle(DevMode.color)
                Text("Building something?").font(.system(size: 15, weight: .semibold))
            }
            Text("Developer Mode marks pages on this computer in orange, and adds a Develop menu with the Web Inspector, device sizes and more.")
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Not Now") { model.dismissCard() }
                Button("Turn On") {
                    model.dismissCard()
                    withAnimation(.smooth(duration: 0.35)) { DevMode.shared.isOn = true }
                }
                .buttonStyle(.borderedProminent)
            }
        }
    }
}
