import SwiftUI
import UIKit

extension Color {
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xff) / 255, green: Double((hex >> 8) & 0xff) / 255, blue: Double(hex & 0xff) / 255)
    }

    /// A dynamic color matching CSS `light-dark(light, dark)`.
    init(light: UInt32, dark: UInt32) {
        self.init(uiColor: UIColor { traits in
            let hex = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: CGFloat((hex >> 16) & 0xff) / 255, green: CGFloat((hex >> 8) & 0xff) / 255,
                           blue: CGFloat(hex & 0xff) / 255, alpha: 1)
        })
    }
}

/// Design tokens from styles.css.
enum Palette {
    static let canvas = Color(light: 0xf3f6f1, dark: 0x161d19)
    static let ink = Color(light: 0x20332b, dark: 0xe2ebe5)
    static let muted = Color(light: 0x52645a, dark: 0xafc1b6)
    static let accent = Color(light: 0x214d3c, dark: 0xb3dfc9)
    static let border = Color(light: 0xd6dfd8, dark: 0x3d5147)
    static let paper = Color(light: 0xffffff, dark: 0x212b25)
    static let field = Color(light: 0xfafcf9, dark: 0x19241e)
    static let fieldBorder = Color(light: 0x899d90, dark: 0x82968a)
    static let tint = Color(light: 0xe7efe8, dark: 0x2b3d32)
    static let hover = Color(light: 0xdbe9df, dark: 0x354a3e)
    static let error = Color(light: 0x8e3125, dark: 0xffb4a6)
    static let mark = Color(light: 0xfff0a8, dark: 0x5b4f12)
    static let sessionHighlight = Color(light: 0xfdf3c4, dark: 0x3e3818)
    static let linked = Color(light: 0xcfe6ff, dark: 0x1f3d5c)
}

struct CardBackground: ViewModifier {
    func body(content: Content) -> some View {
        content
            .background(Palette.paper, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Palette.border))
    }
}

extension View {
    func card() -> some View { modifier(CardBackground()) }
}

struct BorderedPillStyle: ButtonStyle {
    var prominent = false
    var selected = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(prominent ? .semibold : .regular))
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .foregroundStyle(prominent ? Palette.paper : Palette.ink)
            .background(prominent ? Palette.accent : (selected ? Palette.hover : Palette.field),
                        in: RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).stroke(prominent ? Palette.accent : Palette.fieldBorder.opacity(0.6)))
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

extension ButtonStyle where Self == BorderedPillStyle {
    static var pill: BorderedPillStyle { BorderedPillStyle() }
    static var pillProminent: BorderedPillStyle { BorderedPillStyle(prominent: true) }
    static func pill(selected: Bool) -> BorderedPillStyle { BorderedPillStyle(selected: selected) }
}
