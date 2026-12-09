import Foundation
import CoreGraphics

/// A reminder the user makes themselves. The list is stored as JSON under `Key.customReminders`,
/// so settings bind to it with @AppStorage and the scheduler reads it live.
struct CustomReminder: Codable, Identifiable, Equatable {
    enum Size: String, Codable, CaseIterable {
        case small, medium, large
        /// Height of the pill; its text and the check button scale with it.
        var height: CGFloat { switch self { case .small: 48; case .medium: 64; case .large: 84 } }
    }

    var id = UUID()
    var title = "Drink water"
    var symbol = "drop.fill"
    var size = Size.medium
    var minutes = 30
    /// A system sound name, or nil for silence.
    var sound: String? = "Glass"
    /// The sound's loudness as a share of the volume in General.
    var soundLevel = 1.0
    /// Stays on screen until dismissed, and shrinks to an orb when another reminder appears.
    var sticky = false
    var spot = ScreenSpot.center

    static let limit = 5
    static let intervals = [5, 10, 15, 20, 30, 45, 60, 90, 120]
    static let symbols = [("drop.fill", "Water"), ("figure.walk", "Walk"), ("cup.and.saucer.fill", "Tea"),
                          ("pills.fill", "Medicine"), ("fork.knife", "Meal"), ("bed.double.fill", "Rest"),
                          ("leaf.fill", "Breathe"), ("sun.max.fill", "Sunlight"), ("heart.fill", "Heart"), ("bell.fill", "Bell")]

    static func decode(_ json: String) -> [CustomReminder] {
        (try? JSONDecoder().decode([CustomReminder].self, from: Data(json.utf8))) ?? []
    }

    static func encode(_ list: [CustomReminder]) -> String {
        (try? JSONEncoder().encode(list)).flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
    }
}

extension CustomReminder {
    /// A field saved lists don't have yet takes its default, so adding one never empties the list. A missing sound
    /// means silence, because the encoder leaves nil out.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = CustomReminder()
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? d.id
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? d.title
        symbol = try c.decodeIfPresent(String.self, forKey: .symbol) ?? d.symbol
        size = try c.decodeIfPresent(Size.self, forKey: .size) ?? d.size
        minutes = try c.decodeIfPresent(Int.self, forKey: .minutes) ?? d.minutes
        sound = try c.decodeIfPresent(String.self, forKey: .sound)
        soundLevel = try c.decodeIfPresent(Double.self, forKey: .soundLevel) ?? d.soundLevel
        sticky = try c.decodeIfPresent(Bool.self, forKey: .sticky) ?? d.sticky
        spot = try c.decodeIfPresent(ScreenSpot.self, forKey: .spot) ?? d.spot
    }
}
