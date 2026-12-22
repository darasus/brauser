import CoreGraphics

/// Shows a page the way a phone or tablet would get it.
enum DeviceSize: String, CaseIterable, Identifiable {
    case phone, smallPhone, tablet
    var id: String { rawValue }

    var name: String {
        switch self {
        case .phone: "iPhone"
        case .smallPhone: "Small iPhone"
        case .tablet: "iPad"
        }
    }

    var icon: String { self == .tablet ? "ipad" : "iphone" }

    var size: CGSize {
        switch self {
        case .phone: CGSize(width: 402, height: 874)
        case .smallPhone: CGSize(width: 375, height: 667)
        case .tablet: CGSize(width: 820, height: 1180)
        }
    }

    /// What the device's Safari says it is, so sites send their mobile pages.
    var userAgent: String {
        let device = self == .tablet ? "iPad; CPU OS 18_7 like Mac OS X" : "iPhone; CPU iPhone OS 18_7 like Mac OS X"
        return "Mozilla/5.0 (\(device)) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Mobile/15E148 Safari/604.1"
    }
}
