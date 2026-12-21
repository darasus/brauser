import SwiftUI

/// Brauser on the iPhone and iPad: the same model, voice, page control and passwords as the
/// Mac (everything in Shared), under screens made for a phone.
@main
struct BrauserMobileApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            MobileRootView(model: model)
        }
    }
}
