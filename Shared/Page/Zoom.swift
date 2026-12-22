import Foundation

/// How large each site is shown. Kept per site, so it is set once.
enum Zoom {
    static let levels: [Double] = [0.5, 0.67, 0.75, 0.8, 0.9, 1, 1.1, 1.25, 1.5, 1.75, 2, 2.5, 3]
    private static let key = "zoom"

    static func level(for host: String) -> Double {
        (UserDefaults.standard.dictionary(forKey: key)?[host] as? Double) ?? 1
    }

    static func set(_ level: Double, for host: String) {
        guard !host.isEmpty else { return }
        var all = UserDefaults.standard.dictionary(forKey: key) ?? [:]
        // The usual size needs no note.
        all[host] = level == 1 ? nil : level
        UserDefaults.standard.set(all, forKey: key)
    }

    /// The next step up or down from any size.
    static func step(from level: Double, by step: Int) -> Double {
        if step > 0 { return levels.first { $0 > level + 0.001 } ?? levels.last! }
        return levels.last { $0 < level - 0.001 } ?? levels.first!
    }
}
