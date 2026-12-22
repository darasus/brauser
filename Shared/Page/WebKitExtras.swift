import Foundation
import WebKit

/// Things WebKit can do that it has no public call for: sound, and later the inspector. Each
/// is looked up by name first, so if WebKit renames one, that feature disappears and nothing
/// else breaks. Mac only: the App Store doesn't allow this on the iPhone.
enum WebKitExtras {
    #if os(macOS)
    static func setMuted(_ muted: Bool, on view: WKWebView) {
        let selector = NSSelectorFromString("_setPageMuted:")
        guard view.responds(to: selector), let method = view.method(for: selector) else { return }
        typealias Call = @convention(c) (NSObject, Selector, UInt) -> Void
        unsafeBitCast(method, to: Call.self)(view, selector, muted ? 1 : 0)
    }

    /// Calls back whenever the page starts or stops making sound.
    static func watchSound(of view: WKWebView, _ changed: @escaping (Bool) -> Void) -> NSObject? {
        guard view.responds(to: NSSelectorFromString("_isPlayingAudio")) else { return nil }
        return SoundWatch(view, changed)
    }

    private final class SoundWatch: NSObject {
        private static let key = "_isPlayingAudio"
        private nonisolated(unsafe) weak var view: WKWebView?
        private let changed: (Bool) -> Void

        init(_ view: WKWebView, _ changed: @escaping (Bool) -> Void) {
            self.view = view
            self.changed = changed
            super.init()
            view.addObserver(self, forKeyPath: Self.key, context: nil)
        }

        /// Has to happen before the page goes away.
        @objc func stop() {
            view?.removeObserver(self, forKeyPath: Self.key)
            view = nil
        }

        override nonisolated func observeValue(forKeyPath keyPath: String?, of object: Any?, change: [NSKeyValueChangeKey: Any]?, context: UnsafeMutableRawPointer?) {
            MainActor.assumeIsolated { changed(view?.value(forKey: Self.key) as? Bool ?? false) }
        }
    }

    /// Adds "Inspect Element" to the right-click menu.
    static func setInspectable(_ inspectable: Bool, _ view: WKWebView) {
        let preferences = view.configuration.preferences
        let selector = NSSelectorFromString("_setDeveloperExtrasEnabled:")
        guard preferences.responds(to: selector), let method = preferences.method(for: selector) else { return }
        typealias Call = @convention(c) (NSObject, Selector, Bool) -> Void
        unsafeBitCast(method, to: Call.self)(preferences, selector, inspectable)
    }

    static func stopWatching(_ watch: NSObject?) { (watch as? SoundWatch)?.stop() }
    #endif
}
