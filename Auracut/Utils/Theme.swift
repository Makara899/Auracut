import SwiftUI

/// Auracut dark-mode studio color palette and styling constants.
public enum AuracutTheme {
    public static let background = Color(hex: 0x0D0D0F)
    public static let surface = Color(hex: 0x1A1A1E)
    public static let surfaceElevated = Color(hex: 0x242429)
    public static let border = Color.white.opacity(0.08)
    public static let accentCyan = Color(hex: 0x00E5FF)
    public static let accentCoral = Color(hex: 0xFF2A5F)
    public static let beatYellow = Color(hex: 0xFFD60A)
    public static let textPrimary = Color.white
    public static let textSecondary = Color.white.opacity(0.62)
    public static let textMuted = Color.white.opacity(0.38)
}

public extension Color {
    init(hex: UInt32, opacity: Double = 1.0) {
        let r = Double((hex >> 16) & 0xFF) / 255.0
        let g = Double((hex >> 8) & 0xFF) / 255.0
        let b = Double(hex & 0xFF) / 255.0
        self.init(.sRGB, red: r, green: g, blue: b, opacity: opacity)
    }

    init(codable: CodableColor) {
        self.init(.sRGB, red: codable.red, green: codable.green, blue: codable.blue, opacity: codable.alpha)
    }

    var codableColor: CodableColor {
        let ui = UIColor(self)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        ui.getRed(&r, green: &g, blue: &b, alpha: &a)
        return CodableColor(red: Double(r), green: Double(g), blue: Double(b), alpha: Double(a))
    }
}
