import LocalAuthentication
import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// The few places where the Mac and the iPhone need different calls for the same thing.
/// Everything else in Shared is the same code on both.

enum Clipboard {
    static func copy(_ text: String) {
        #if os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #else
        UIPasteboard.general.string = text
        #endif
    }

    /// Goes up each time the clipboard's contents change.
    static var changeCount: Int {
        #if os(macOS)
        NSPasteboard.general.changeCount
        #else
        UIPasteboard.general.changeCount
        #endif
    }

    static func clear() {
        #if os(macOS)
        NSPasteboard.general.clearContents()
        #else
        UIPasteboard.general.items = []
        #endif
    }
}

enum Device {
    /// "Mac" or "iPhone", for sentences that say where something is kept.
    static var name: String {
        #if os(macOS)
        "Mac"
        #else
        UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
        #endif
    }

    /// What this device checks before a password is filled: "Touch ID", "Face ID", or the
    /// passcode when it has neither.
    static let unlockName: String = {
        let context = LAContext()
        _ = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
        switch context.biometryType {
        case .faceID: return "Face ID"
        case .touchID: return "Touch ID"
        case .opticID: return "Optic ID"
        default:
            #if os(macOS)
            return "your password"
            #else
            return "your passcode"
            #endif
        }
    }()

    /// Re-encodes an image the page exported as a JPEG, smaller to send.
    static func jpeg(from data: Data, quality: CGFloat = 0.7) -> Data? {
        #if os(macOS)
        NSBitmapImageRep(data: data)?.representation(using: .jpeg, properties: [.compressionFactor: quality])
        #else
        UIImage(data: data)?.jpegData(compressionQuality: quality)
        #endif
    }
}

/// The Mac's list of tabs: how wide it starts and how far it can be dragged.
enum TabsList {
    static let defaultWidth: CGFloat = 236
    static let widths: ClosedRange<CGFloat> = 170...460
}

extension Animation {
    /// The capsule changing between the full input and the small pill: one soft spring for
    /// its size, place and the fade under it, with a slight overshoot.
    static let promptReshape = Animation.spring(duration: 0.5, bounce: 0.18)
}

extension Glass {
    /// Light, frosted glass: a strong white wash over the blur, so it reads as frosted
    /// rather than clear and dark text stays readable over busy or dark pages.
    static var readable: Glass {
        .regular.tint(.white.opacity(0.6))
    }
}
