import AppKit
import Observation
import SwiftUI

/// The browser windows. AppKit ones made here rather than by SwiftUI, because Brauser decides
/// what each shows (last time's tabs, a private window, a tab dragged out) and where links from
/// other apps go.
@Observable
final class Windows: NSObject, NSWindowDelegate {
    static let shared = Windows()

    /// The window the menus act on: the one used last.
    private(set) var front: AppModel?
    /// A browser window has the keyboard, not Settings.
    private(set) var isFrontKey = false

    @ObservationIgnored private var windows: [ObjectIdentifier: NSWindow] = [:]
    @ObservationIgnored private var keys: Any?
    /// Links that started Brauser. They arrive before last time's windows are back.
    @ObservationIgnored private var waiting: [URL] = []
    @ObservationIgnored private var isStarted = false

    static let minimum = CGSize(width: 860, height: 560)
    private static let frameKey = "windowFrame"

    func start() {
        AppModel.openWindow = { [weak self] model, saved in self?.open(model, frame: saved?.frame) }
        Session.shared.frame = { [weak self] model in self?.window(of: model)?.frameDescriptor }
        // More shortcuts than the menus list.
        keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            MainActor.assumeIsolated { self?.handles(event) == true } ? nil : event
        }
        let saved = Session.shared.restore().filter { !$0.tabs.isEmpty || $0.activePin != nil }
        if saved.isEmpty { newWindow() }
        for window in saved { open(AppModel(restoring: window), frame: window.frame) }
        isStarted = true
        if !waiting.isEmpty { open(waiting) }
        waiting = []
    }

    func newWindow() { open(AppModel()) }

    func window(of model: AppModel) -> NSWindow? { windows[ObjectIdentifier(model)] }
    private func model(of window: NSWindow?) -> AppModel? { Session.shared.windows.first { self.window(of: $0) === window } }

    private func open(_ model: AppModel, frame: String? = nil) {
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 1280, height: 820),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.tabbingMode = .disallowed
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.collectionBehavior.insert(.fullScreenPrimary)
        window.contentMinSize = Self.minimum
        let view = NSHostingView(rootView: RootView(model: model))
        view.sizingOptions = []
        window.contentView = view
        window.delegate = self
        windows[ObjectIdentifier(model)] = window
        model.closeWindow = { [weak window] in window?.performClose(nil) }

        if let frame {
            window.setFrame(from: frame)
        } else if let front, let other = self.window(of: front) {
            window.setFrame(other.frame.offsetBy(dx: 26, dy: -26), display: false)
        } else if let last = UserDefaults.standard.string(forKey: Self.frameKey) {
            window.setFrame(from: last)
        } else {
            window.center()
        }
        Self.hideButtons(of: window)
        Session.shared.opened(model)
        front = model
        window.makeKeyAndOrderFront(nil)
        // Straight to typing: there is nothing else to do on an empty page.
        if model.browser.active.isBlank, !History.isTesting { model.bar.open() }
    }

    /// A link from another app: in the front window, or a new one.
    func open(_ urls: [URL]) {
        guard isStarted else { return waiting += urls }
        if front == nil || front?.isPrivate == true {
            if let other = Session.shared.windows.last(where: { !$0.isPrivate }) { front = other } else { newWindow() }
        }
        guard let front else { return }
        front.bar.close()
        for url in urls { front.open(url, inNewTab: true) }
        window(of: front)?.makeKeyAndOrderFront(nil)
    }

    private func handles(_ event: NSEvent) -> Bool {
        guard let model = model(of: event.window) else { return false }
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        let tabs = model.browser.tabs
        if flags == .command, let number = Int(event.charactersIgnoringModifiers ?? ""), (1...9).contains(number) {
            // ⌘9 is the last tab, however many there are.
            let index = number == 9 ? tabs.count - 1 : number - 1
            if tabs.indices.contains(index) { model.browser.select(index) }
            return true
        }
        // "+" without having to hold ⇧.
        if flags == .command, event.charactersIgnoringModifiers == "=" { model.zoom(1); return true }
        if flags == [.command, .shift], event.keyCode == 30 || event.keyCode == 33 {
            if event.keyCode == 30 { model.browser.nextTab() } else { model.browser.previousTab() }
            return true
        }
        return false
    }

    // MARK: NSWindowDelegate

    func windowDidBecomeKey(_ note: Notification) {
        guard let window = note.object as? NSWindow, let model = model(of: window) else { return }
        front = model
        isFrontKey = true
        Self.hideButtons(of: window)
    }

    func windowDidResignKey(_ note: Notification) { isFrontKey = false }

    func windowDidMove(_ note: Notification) { remember(note) }

    func windowDidResize(_ note: Notification) {
        remember(note)
        (note.object as? NSWindow).map(Self.hideButtons)
    }

    func windowDidEnterFullScreen(_ note: Notification) { (note.object as? NSWindow).map(Self.hideButtons) }
    func windowDidExitFullScreen(_ note: Notification) { (note.object as? NSWindow).map(Self.hideButtons) }

    func windowWillClose(_ note: Notification) {
        guard let window = note.object as? NSWindow, let model = model(of: window) else { return }
        model.close()
        windows[ObjectIdentifier(model)] = nil
        if front === model { front = Session.shared.windows.last }
        // Not in the middle of AppKit closing it.
        DispatchQueue.main.async { window.contentView = nil }
    }

    private func remember(_ note: Notification) {
        guard let window = note.object as? NSWindow, !window.styleMask.contains(.fullScreen) else { return }
        UserDefaults.standard.set(window.frameDescriptor, forKey: Self.frameKey)
        Session.shared.save()
    }

    /// AppKit brings the three buttons back around full screen and resizing.
    private static func hideButtons(of window: NSWindow) {
        for kind: NSWindow.ButtonType in [.closeButton, .miniaturizeButton, .zoomButton] {
            window.standardWindowButton(kind)?.isHidden = true
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) { Windows.shared.start() }

    func applicationShouldHandleReopen(_ app: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if Session.shared.windows.isEmpty { Windows.shared.newWindow(); return false }
        return true
    }

    func application(_ application: NSApplication, open urls: [URL]) { Windows.shared.open(urls) }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func applicationWillTerminate(_ notification: Notification) { Session.shared.saveNow() }
    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }
}
