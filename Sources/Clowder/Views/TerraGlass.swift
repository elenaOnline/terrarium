import SwiftUI

extension View {
    /// The frosted bar the environment header rides on — translucent so the desk reads through.
    func headerBarGlass(_ p: Palette) -> some View { modifier(HeaderBarGlass(p: p)) }
    /// The name pill — translucent glass, not solid white (kept as glassy as the backdrop).
    func namePillGlass(_ p: Palette) -> some View { modifier(NamePillGlass(p: p)) }
    /// The floating hover popover.
    func popoverGlass(_ p: Palette) -> some View { modifier(PopoverGlass(p: p)) }
}

private struct HeaderBarGlass: ViewModifier {
    let p: Palette
    @Environment(\.glassOpacity) private var glassOpacity
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: TerraGeometry.headerBarRadius, style: .continuous)
        content
            .background(.ultraThinMaterial.opacity(glassOpacity), in: shape)
            .overlay(shape.strokeBorder(.white.opacity(p.isDark ? 0.12 : 0.55), lineWidth: 1))
            .shadow(color: p.shadow.opacity(0.12), radius: 5, y: 2)
    }
}

private struct NamePillGlass: ViewModifier {
    let p: Palette
    @Environment(\.glassOpacity) private var glassOpacity
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: TerraGeometry.controlRadius, style: .continuous)
        content
            .background(.ultraThinMaterial.opacity(glassOpacity), in: shape)
            .overlay(shape.strokeBorder(.white.opacity(p.isDark ? 0.12 : 0.28), lineWidth: 1))
            .shadow(color: p.shadow.opacity(p.isDark ? 0.12 : 0), radius: 3, y: 1)
    }
}

private struct PopoverGlass: ViewModifier {
    let p: Palette
    @Environment(\.glassOpacity) private var glassOpacity
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        content
            // Floored so the popover's detail text stays readable even at a low global glass setting.
            .background(.thinMaterial.opacity(max(0.5, glassOpacity)), in: shape)
            .overlay(shape.strokeBorder(.white.opacity(p.isDark ? 0.14 : 0.6), lineWidth: 1))
            .shadow(color: p.shadow.opacity(0.34), radius: 24, y: 14)
            .shadow(color: p.shadow.opacity(0.16), radius: 6, y: 3)
    }
}
