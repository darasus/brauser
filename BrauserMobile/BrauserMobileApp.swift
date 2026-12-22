import SwiftUI

/// Brauser on the iPhone and iPad: the same tabs, downloads and passwords as the
/// Mac (everything in Shared), under screens made for a phone.
@main
struct BrauserMobileApp: App {
    @State private var model = Self.restored()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            MobileRootView(model: model)
        }
        .onChange(of: phase) { _, phase in
            // The system can end the app any time after this.
            if phase == .background { Session.shared.saveNow() }
        }
    }

    private static func restored() -> AppModel {
        let model = AppModel(restoring: Session.shared.restore().first)
        Session.shared.opened(model)
        return model
    }
}
