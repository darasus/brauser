import SwiftUI

/// The content of the glass card above the address bar.
struct CardView: View {
    let card: Card
    let model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            switch card {
            case .downloads:
                Label("Downloads", systemImage: "arrow.down.circle")
                    .font(.system(size: 15, weight: .semibold))
                DownloadsList(model: model)
            case .developerMode:
                DevModeOffer(model: model)
            case .clearData:
                ClearDataCard(model: model)
            }
        }
        .padding(20)
    }
}
