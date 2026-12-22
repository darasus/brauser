import AppKit
import WebKit

/// WebKit's own Web Inspector, the one Safari has. Opening it from an app has no public call,
/// so each is looked up by name first; if one is gone, `isAvailable` hides the menu items.
enum Inspector {
    private static func inspector(of view: WKWebView?) -> NSObject? {
        guard let view, view.responds(to: NSSelectorFromString("_inspector")) else { return nil }
        return view.value(forKey: "_inspector") as? NSObject
    }

    private static func call(_ name: String, on inspector: NSObject) {
        let selector = NSSelectorFromString(name)
        if inspector.responds(to: selector) { inspector.perform(selector) }
    }

    static func isVisible(_ tab: Tab) -> Bool {
        guard let inspector = inspector(of: tab.webView), inspector.responds(to: NSSelectorFromString("isVisible")) else { return false }
        return inspector.value(forKey: "isVisible") as? Bool ?? false
    }

    static func toggle(_ tab: Tab) {
        guard let inspector = inspector(of: tab.webView) else { return }
        // "hide" only puts it away; closing also lets go of the page.
        call(isVisible(tab) ? "close" : "show", on: inspector)
    }

    static func showConsole(_ tab: Tab) {
        guard let inspector = inspector(of: tab.webView) else { return }
        if !isVisible(tab) { call("show", on: inspector) }
        call("showConsole", on: inspector)
    }

    /// The next click on the page picks an element.
    static func pickElement(_ tab: Tab) {
        guard let inspector = inspector(of: tab.webView) else { return }
        if !isVisible(tab) { call("show", on: inspector) }
        call("toggleElementSelection", on: inspector)
    }
}

extension AppModel {
    /// Forgets what this site saved, and only this site, then loads it again as a first visit.
    func clearSiteData() {
        let tab = browser.active
        guard let host = tab.address?.host(percentEncoded: false)?.lowercased() else { return }
        let store = browser.store
        Task {
            let types = WKWebsiteDataStore.allWebsiteDataTypes()
            // WebKit keeps records by registered domain ("example.com" for "app.example.com").
            let records = await store.dataRecords(ofTypes: types).filter { host == $0.displayName || host.hasSuffix(".\($0.displayName)") }
            await store.removeData(ofTypes: types, for: records)
            tab.reload(ignoringCache: true)
            show("Data of \(tab.host) cleared")
        }
    }
}
