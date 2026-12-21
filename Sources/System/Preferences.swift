import Combine
import SwiftUI

struct PrefValues: Codable, Equatable {
    var scale = 1.0
    var dim = 0.0
    var warmth = 0.0
    var glass = 0.75
    var accent = "blue"
    var webTheme = "auto"
    var dockSize = 64.0
    var iconSize = 76.0
    var labels = true
    var snap = true
    var restore = true
    var sensitivity = 2.2
    var scrollSpeed = 1.6
    var naturalScroll = true
    var widgets = ["clock", "weather", "calendar", "battery"]
    var city = "București"
    var latitude = 44.43
    var longitude = 26.10
    /// Iconițele fixate în Dock, în ordine.
    var dock = ["browser", "photos", "outlook", "teams", "lightroom", "vscode", "youtube", "files", "settings"]
    /// Locul din grilă al fiecărei iconițe așezate de utilizator.
    var home: [String: Int] = [:]
}

@MainActor
final class Preferences: ObservableObject {
    static let shared = Preferences()
    private static let key = "preferences"

    @Published private(set) var values = PrefValues()

    init() {
        if let data = UserDefaults.standard.data(forKey: Self.key),
           let saved = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let merged = Self.merge(PrefValues(), saved) {
            values = merged
        }
        Layout.dockIcon = values.dockSize
    }

    var dictionary: [String: Any] { Self.dictionary(values) }

    private static func dictionary(_ values: PrefValues) -> [String: Any] {
        guard let data = try? JSONEncoder().encode(values) else { return [:] }
        return (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
    }

    /// Pornește de la valorile existente, ca o cheie lipsă sau greșită să nu strice restul.
    private static func merge(_ base: PrefValues, _ changes: [String: Any]) -> PrefValues? {
        var result = base
        for (key, value) in changes {
            var all = dictionary(result)
            guard all[key] != nil else { continue }
            all[key] = value
            if JSONSerialization.isValidJSONObject(all), let data = try? JSONSerialization.data(withJSONObject: all),
               let next = try? JSONDecoder().decode(PrefValues.self, from: data) { result = next }
        }
        result.scale = min(max(result.scale, 0.7), 2)
        result.dim = min(max(result.dim, 0), 0.7)
        result.warmth = min(max(result.warmth, 0), 1)
        result.glass = min(max(result.glass, 0), 1)
        result.dockSize = min(max(result.dockSize, 44), 84)
        result.iconSize = min(max(result.iconSize, 56), 96)
        result.sensitivity = min(max(result.sensitivity, 1), 4)
        result.scrollSpeed = min(max(result.scrollSpeed, 0.6), 4)
        return result
    }

    func set(_ key: String, _ value: Any) {
        update { $0 = Self.merge($0, [key: value]) ?? $0 }
    }

    func update(_ change: (inout PrefValues) -> Void) {
        var next = values
        change(&next)
        guard next != values else { return }
        Layout.dockIcon = next.dockSize
        values = next
        if let data = try? JSONEncoder().encode(next) { UserDefaults.standard.set(data, forKey: Self.key) }
    }

    var accentColor: Color {
        switch values.accent {
        case "purple": return Catalog.hex(0xBF5AF2)
        case "pink": return Catalog.hex(0xFF375F)
        case "orange": return Catalog.hex(0xFF9F0A)
        case "green": return Catalog.hex(0x30D158)
        case "graphite": return Catalog.hex(0x8E8E93)
        default: return Catalog.hex(0x0A84FF)
        }
    }

    var webStyle: UIUserInterfaceStyle {
        switch values.webTheme {
        case "light": return .light
        case "dark": return .dark
        default: return .unspecified
        }
    }
}
