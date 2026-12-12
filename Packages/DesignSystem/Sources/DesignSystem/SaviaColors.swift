import SwiftUI

/// Clean White iOS 26 Liquid Glass color palette for Savia.
/// Only approved calm ceramic surfaces and four muted botanical accents are defined here.
public enum SaviaColors {
    // MARK: - Hex Specifications (for tests and audit traceability)
    public enum Hex {
        public static let canvasCeramic: UInt32 = 0xF8F7F4
        public static let surfaceCard: UInt32 = 0xFFFFFF
        public static let surfaceRecessed: UInt32 = 0xF2EFE9
        public static let surfaceWarmTint: UInt32 = 0xF6F2EC
        public static let userBubble: UInt32 = 0xEDE9E2
        public static let borderDivider: UInt32 = 0xE6E2DA
        public static let inkPrimary: UInt32 = 0x1C1B19
        public static let inkSecondary: UInt32 = 0x5E5A53
        /// WCAG AA compliant tertiary ink: 5.06:1 on `#FFFFFF` and 4.72:1 on `#F8F7F4`.
        public static let inkTertiary: UInt32 = 0x736E66
        /// WCAG AA compliant text-only ochre: 5.40:1 on `#FFFFFF` and 5.04:1 on `#F8F7F4`.
        public static let ochreText: UInt32 = 0x8F6115
        /// WCAG AA compliant text-only terracotta: 5.65:1 on `#FFFFFF` and 5.28:1 on `#F8F7F4`.
        public static let terracottaText: UInt32 = 0xA94A33
        /// WCAG AA compliant text-only sage: 7.45:1 on `#FFFFFF` and 6.95:1 on `#F8F7F4`.
        public static let sageText: UInt32 = 0x325E44
        /// Cobalt is reserved strictly for water actions and watering rhythm visuals.
        public static let waterPrimary: UInt32 = 0x2568B0
        public static let waterPressed: UInt32 = 0x1E5693
        public static let waterTint: UInt32 = 0xEAF2FB
        /// Sage is the primary app tint for selection, send, save, and confirmation states.
        public static let sagePrimary: UInt32 = 0x3F7354
        public static let sageTint: UInt32 = 0xEBF4EE
        public static let terracottaPrimary: UInt32 = 0xC2593F
        public static let terracottaTint: UInt32 = 0xFBECE8
        public static let ochrePrimary: UInt32 = 0xB87D23
        public static let ochreTint: UInt32 = 0xFDF5E6
    }

    // MARK: - Surfaces & Borders
    public static let canvasCeramic = Color(saviaHex: Hex.canvasCeramic)
    public static let surfaceCard = Color(saviaHex: Hex.surfaceCard)
    public static let surfaceRecessed = Color(saviaHex: Hex.surfaceRecessed)
    public static let surfaceWarmTint = Color(saviaHex: Hex.surfaceWarmTint)
    public static let userBubble = Color(saviaHex: Hex.userBubble)
    public static let borderDivider = Color(saviaHex: Hex.borderDivider)

    // MARK: - Glass & Photo Hairlines
    public static let glassChrome = Color.white.opacity(0.72)
    public static let glassClearOverlay = Color.white.opacity(0.62)
    public static let glassSpecular = Color.white.opacity(0.85)
    public static let glassHairline = Color(saviaHex: Hex.inkPrimary, opacity: 0.08)
    /// Subtle 6% ink inner edge separating light photography from white cards.
    public static let photoHairline = Color(saviaHex: Hex.inkPrimary, opacity: 0.06)

    // MARK: - Ink Hierarchy
    public static let inkPrimary = Color(saviaHex: Hex.inkPrimary)
    public static let inkSecondary = Color(saviaHex: Hex.inkSecondary)
    public static let inkTertiary = Color(saviaHex: Hex.inkTertiary)

    // MARK: - Four Approved Muted Accents
    public static let waterPrimary = Color(saviaHex: Hex.waterPrimary)
    public static let waterPressed = Color(saviaHex: Hex.waterPressed)
    public static let waterTint = Color(saviaHex: Hex.waterTint)

    public static let sagePrimary = Color(saviaHex: Hex.sagePrimary)
    public static let sageTint = Color(saviaHex: Hex.sageTint)

    public static let terracottaPrimary = Color(saviaHex: Hex.terracottaPrimary)
    public static let terracottaTint = Color(saviaHex: Hex.terracottaTint)

    public static let ochrePrimary = Color(saviaHex: Hex.ochrePrimary)
    public static let ochreTint = Color(saviaHex: Hex.ochreTint)

    // MARK: - Accessible Text-Only Semantic Colors (WCAG AA >= 4.5:1 on white & ceramic)
    /// Darkened ochre strictly for status/body text (`#8F6115`, 5.4:1 on white).
    public static let ochreText = Color(saviaHex: Hex.ochreText)
    /// Darkened terracotta strictly for destructive/urgent text (`#A94A33`, 5.6:1 on white).
    public static let terracottaText = Color(saviaHex: Hex.terracottaText)
    /// Darkened sage strictly for small confidence/confirmation text (`#325E44`, 7.4:1 on white).
    public static let sageText = Color(saviaHex: Hex.sageText)

    // MARK: - Concise Semantic Aliases
    public static let ink = inkPrimary
    public static let sage = sagePrimary
    public static let cobalt = waterPrimary
    public static let terracotta = terracottaPrimary
    public static let ochre = ochrePrimary

    // MARK: - Warm Shadows
    public static let cardShadow = Color(saviaHex: Hex.inkPrimary, opacity: 0.05)
    public static let floatingShadow = Color(saviaHex: Hex.inkPrimary, opacity: 0.08)
}

public extension Color {
    init(saviaHex hex: UInt32, opacity: Double = 1.0) {
        let red = Double((hex >> 16) & 0xFF) / 255.0
        let green = Double((hex >> 8) & 0xFF) / 255.0
        let blue = Double(hex & 0xFF) / 255.0
        self.init(.sRGB, red: red, green: green, blue: blue, opacity: opacity)
    }
}
