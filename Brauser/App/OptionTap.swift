import AppKit

/// Notices a tap of the Option key on its own (pressed and released quickly with
/// nothing else), which starts or stops listening. ⌥ with another key, or a held
/// ⌥, is left alone.
final class OptionTap {
    private var monitor: Any?
    private var pressedAt: Date?
    private var usedWithSomethingElse = false
    private var action: (() -> Void)?

    static let maximumTap: TimeInterval = 0.45

    func start(_ action: @escaping () -> Void) {
        guard monitor == nil else { return }
        self.action = action
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged, .keyDown, .leftMouseDown, .rightMouseDown, .scrollWheel]) { [weak self] event in
            MainActor.assumeIsolated { self?.handle(event) }
            return event
        }
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }

    private func handle(_ event: NSEvent) {
        guard event.type == .flagsChanged else {
            if pressedAt != nil { usedWithSomethingElse = true }
            return
        }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.capsLock, .numericPad, .function])
        if flags == .option {
            if pressedAt == nil {
                pressedAt = Date()
                usedWithSomethingElse = false
            }
        } else if flags.isEmpty, let pressedAt {
            self.pressedAt = nil
            if !usedWithSomethingElse, Date().timeIntervalSince(pressedAt) < Self.maximumTap {
                action?()
            }
        } else {
            // Another modifier joined in: not a tap.
            usedWithSomethingElse = true
        }
    }
}
