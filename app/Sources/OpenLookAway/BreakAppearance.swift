import SwiftUI

/// The settings editor and break background use the same persistent profile.
struct BreakAppearance: DynamicProperty {
    @AppStorage var saturation: Double
    @AppStorage var brightness: Double
    @AppStorage var overlay: Double

    init(dark: Bool) {
        let prefix = dark ? "darkBreak." : "lightBreak."
        _saturation = AppStorage(wrappedValue: 1, prefix + "saturation")
        _brightness = AppStorage(wrappedValue: dark ? -0.08 : 0, prefix + "brightness")
        _overlay = AppStorage(wrappedValue: dark ? 0.18 : 0, prefix + "overlay")
    }
}

struct BreakBackdropStyle: ViewModifier {
    let appearance: BreakAppearance

    init(dark: Bool) { appearance = BreakAppearance(dark: dark) }

    func body(content: Content) -> some View {
        content.saturation(appearance.saturation)
            .brightness(appearance.brightness)
            .overlay(Color.black.opacity(appearance.overlay))
    }
}
