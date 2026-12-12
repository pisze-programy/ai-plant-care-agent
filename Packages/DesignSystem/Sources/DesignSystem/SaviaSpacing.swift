import SwiftUI

/// 4 pt spacing grid and editorial layout rhythm for Savia.
public enum SaviaSpacing {
    public static let xs: CGFloat = 4
    public static let sm: CGFloat = 8
    public static let md: CGFloat = 12
    public static let lg: CGFloat = 16
    public static let xl: CGFloat = 20
    public static let xxl: CGFloat = 24
    public static let sectionGap: CGFloat = 32

    /// Standard screen horizontal margin (`20 pt`).
    public static let screenMargin: CGFloat = 20

    /// Standard content card padding (`16 pt`) and hero card padding (`20 pt`).
    public static let cardPadding: CGFloat = 16
    public static let heroCardPadding: CGFloat = 20

    /// Minimum interactive plant row height (`68 pt`) and touch target (`44 pt`).
    public static let plantRowMinHeight: CGFloat = 68
    public static let minTouchTarget: CGFloat = 44

    /// Reserved bottom scroll inset on screens hosting the split 3-tab Liquid Glass bar.
    public static let splitBarBottomInset: CGFloat = 102

    /// Reserved bottom scroll inset on chat and journal screens with floating composer/CTA.
    public static let composerBottomInset: CGFloat = 84
}

/// Corner radii aligned with iOS 26 continuous squircles.
public enum SaviaRadius {
    public static let sm: CGFloat = 12
    public static let thumb: CGFloat = 14
    public static let md: CGFloat = 16
    public static let chatBubble: CGFloat = 20
    public static let lg: CGFloat = 22
    public static let comparisonCard: CGFloat = 24
    public static let card: CGFloat = 26
    public static let heroCard: CGFloat = 28
    public static let xl: CGFloat = 30
    public static let pill: CGFloat = 9999
}

public extension View {
    /// Elevation L1 soft warm shadow for white content cards (`ink 5%, radius 14, y 4`).
    func saviaCardShadow() -> some View {
        shadow(color: SaviaColors.cardShadow, radius: 14, x: 0, y: 4)
    }

    /// Deeper warm shadow for non-glass elevated elements when Reduce Transparency is active.
    func saviaFloatingShadow() -> some View {
        shadow(color: SaviaColors.floatingShadow, radius: 16, x: 0, y: 10)
    }
}
