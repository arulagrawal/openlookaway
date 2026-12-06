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
    /// Stays on screen until dismissed, and shrinks to an orb when another reminder appears.
    var sticky = false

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
