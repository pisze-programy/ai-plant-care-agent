import SwiftUI

/// 4 pt spacing grid and safe chrome metrics from `docs/07-ui-mockups-and-design-system.md`.
public enum SaviaSpacing {
    public static let xs: CGFloat = 4
    public static let sm: CGFloat = 8
    public static let md: CGFloat = 12
    public static let lg: CGFloat = 16
    public static let xl: CGFloat = 20

    /// Reserved bottom scroll inset on screens hosting the split 3-tab Liquid Glass bar.
    public static let splitBarBottomInset: CGFloat = 102

    /// Reserved bottom scroll inset on chat and journal screens with floating composer/CTA.
    public static let composerBottomInset: CGFloat = 84
}

/// Corner radii aligned with iOS 26 continuous squircles.
public enum SaviaRadius {
    public static let sm: CGFloat = 12
    public static let md: CGFloat = 16
    public static let lg: CGFloat = 22
    public static let xl: CGFloat = 30
    public static let pill: CGFloat = 9999
}

public extension View {
    /// Soft warm shadow for standard white content cards (`0 4px 18px rgba(28, 27, 25, 0.05)`).
    func saviaCardShadow() -> some View {
        shadow(color: SaviaColors.cardShadow, radius: 9, x: 0, y: 4)
    }

    /// Deeper warm shadow for floating Liquid Glass chrome and Today hero cards.
    func saviaFloatingShadow() -> some View {
        shadow(color: SaviaColors.floatingShadow, radius: 16, x: 0, y: 10)
    }
}
