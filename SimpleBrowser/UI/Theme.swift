import SwiftUI

extension Color {
    init(hex: UInt32, alpha: Double = 1) {
        self.init(.sRGB, red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255, opacity: alpha)
    }
}

/// Colors of the PC's tokens.css / look-bunt.css ("Papier und Tinte").
struct Palette {
    let bg, surface, surface2, paper, field, text, text2, text3, ink, inkContrast, border, seal, danger: Color
    let glows: [Color]
    let bunt: Bool
    let dark: Bool

    static func make(look: String, dark: Bool) -> Palette {
        let bunt = look != "sw"
        if dark {
            return Palette(bg: Color(hex: 0x12110F), surface: Color(hex: 0x22201D), surface2: Color(hex: 0x1A1916),
                           paper: Color(hex: 0x1A1916), field: Color(hex: 0x1C1B18), text: Color(hex: 0xF4F0E9),
                           text2: Color(hex: 0xB3ADA3), text3: Color(hex: 0x8F897F), ink: Color(hex: 0xF4F0E9),
                           inkContrast: Color(hex: 0x171614), border: Color(hex: 0xF4F0E9, alpha: 0.1),
                           seal: Color(hex: 0x8FC7A6), danger: Color(hex: 0xEC8A72),
                           glows: bunt ? [Color(hex: 0x5B4E8C), Color(hex: 0x8A5340), Color(hex: 0x2F6B56)] : [],
                           bunt: bunt, dark: true)
        }
        return Palette(bg: Color(hex: bunt ? 0xF2EDE5 : 0xF7F4EF), surface: .white, surface2: Color(hex: 0xEFEAE2),
                       paper: Color(hex: bunt ? 0xFBF9F6 : 0xFBF9F5), field: Color(hex: 0xFCFAF7), text: Color(hex: 0x1D1B18),
                       text2: Color(hex: 0x5D5850), text3: Color(hex: 0x736D64), ink: Color(hex: 0x1D1B18),
                       inkContrast: Color(hex: 0xFBF9F6), border: Color(hex: 0x1D1B18, alpha: 0.1),
                       seal: Color(hex: 0x2F6B4F), danger: Color(hex: 0xB0432F),
                       glows: bunt ? [Color(hex: 0xCFC3F7), Color(hex: 0xF9CDB8), Color(hex: 0xBFE6D5)] : [],
                       bunt: bunt, dark: false)
    }
}

private struct PaletteKey: EnvironmentKey {
    static let defaultValue = Palette.make(look: "bunt", dark: false)
}

extension EnvironmentValues {
    var palette: Palette {
        get { self[PaletteKey.self] }
        set { self[PaletteKey.self] = newValue }
    }
}

enum Fonts {
    static func ui(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .custom("Inter", size: size).weight(weight)
    }

    static func serif(_ size: CGFloat, italic: Bool = false) -> Font {
        .custom(italic ? "InstrumentSerif-Italic" : "InstrumentSerif-Regular", size: size)
    }

    /// The greeting's fonts, the same three as on the PC (`greetfonts.ts`). The scripts are
    /// drawn a little bigger so all three look the same size.
    static let greetings: [(key: String, name: String)] =
        [("serif", "Klassisch"), ("dancing-script", "Dancing Script"), ("caveat", "Caveat")]

    static func greeting(_ key: String, _ size: CGFloat, italic: Bool = false) -> Font {
        switch key {
        case "dancing-script": return .custom("DancingScript-Regular", size: size * 1.02)
        case "caveat": return .custom("Caveat-Regular", size: size * 1.18)
        default: return serif(size, italic: italic)
        }
    }
}

/// Soft colored blobs behind the start page in the "bunt" look. Gradients instead of a blur:
/// a blur over the whole screen was computed again for every card and every scroll step.
struct GlowBackground: View {
    @Environment(\.palette) var p

    var body: some View {
        ZStack {
            p.bg
            if p.bunt {
                GeometryReader { g in
                    let r = g.size.width * 0.8
                    ZStack {
                        glow(p.glows[0], .init(x: 0.15, y: 0.22), r)
                        glow(p.glows[1], .init(x: 0.9, y: 0.45), r * 0.95)
                        glow(p.glows[2], .init(x: 0.4, y: 0.82), r)
                    }
                }
            }
        }
        .ignoresSafeArea()
    }

    private func glow(_ color: Color, _ center: UnitPoint, _ radius: CGFloat) -> some View {
        RadialGradient(stops: [.init(color: color.opacity(0.7), location: 0), .init(color: color.opacity(0.42), location: 0.45),
                               .init(color: color.opacity(0.12), location: 0.8), .init(color: color.opacity(0), location: 1)],
                       center: center, startRadius: 0, endRadius: radius)
    }
}

struct Card<Content: View>: View {
    @Environment(\.palette) var p
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(p.bunt ? AnyShapeStyle(Material.ultraThinMaterial) : AnyShapeStyle(p.surface))
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(p.border))
    }
}

struct InkButtonStyle: ButtonStyle {
    @Environment(\.palette) var p
    var secondary = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Fonts.ui(15, .semibold))
            .padding(.horizontal, 18).padding(.vertical, 11)
            .foregroundStyle(secondary ? p.text : p.inkContrast)
            .background(secondary ? p.surface2 : p.ink, in: Capsule())
            .opacity(configuration.isPressed ? 0.75 : 1)
    }
}
