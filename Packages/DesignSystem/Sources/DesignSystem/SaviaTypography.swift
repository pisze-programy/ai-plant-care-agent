import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// Typography system pairing Apple `New York` serif headings with `SF Pro` UI copy.
/// Aligned with the Savia 2026 editorial type scale and Dynamic Type.
public enum SaviaTypography {
    // MARK: - Canonical Editorial Roles

    /// 40 pt Semibold New York serif for full-bleed plant and room hero titles.
    public static let heroTitle: Font = .system(size: 40, weight: .semibold, design: .serif)

    /// 34 pt Bold New York serif for root tab titles (`My Plants`, `Settings`).
    public static let pageTitle: Font = .system(.largeTitle, design: .serif).weight(.bold)

    /// 30 pt Semibold New York serif for camera-identified species titles.
    public static let speciesHeadline: Font = .system(size: 30, weight: .semibold, design: .serif)

    /// 22–24 pt Semibold New York serif (max one per screen: Today headline or diagnosis title).
    public static let editorialHeadline: Font = .system(.title2, design: .serif).weight(.semibold)

    /// 24 pt Semibold New York serif for prominent Today card headlines.
    public static let todayHeadline: Font = .system(size: 24, weight: .semibold, design: .serif)

    /// 20 pt Semibold SF Pro (`.title3`) sentence-case section headers (`Living Room`, `Care Journal`).
    public static let sectionHeader: Font = .system(.title3, design: .default).weight(.semibold)

    /// 17 pt Semibold SF Pro (`.headline`) for all list plant names and row titles.
    public static let rowTitle: Font = .system(.headline, design: .default)

    /// 17 pt Regular SF Pro (`.body`) for chat messages, care steps, and memories.
    public static let chatBody: Font = .system(.body, design: .default)

    /// 15 pt Regular SF Pro (`.subheadline`) for secondary row subtitles and helper lines.
    public static let secondary: Font = .system(.subheadline, design: .default)

    /// 13 pt Regular SF Pro (`.footnote`) with tabular digits for dates, counts, and sources.
    public static let captionTabular: Font = .system(.footnote, design: .default).monospacedDigit()

    /// 22 pt Semibold SF Pro with tabular digits for Plant Detail fact metrics.
    public static let factValue: Font = .system(.title2, design: .default).weight(.semibold).monospacedDigit()

    // MARK: - Backwards-Compatible Legacy Aliases

    /// 34 pt Bold New York serif (`My Plants`, `Settings`).
    public static let displayPageTitle: Font = pageTitle

    /// 28–30 pt Semibold New York serif (identified species heading in Camera Add sheet).
    public static let displaySpeciesTitle: Font = .system(.title, design: .serif).weight(.semibold)

    /// 22 pt Semibold New York serif (sheet titles and room headers).
    public static let displaySheetTitle: Font = editorialHeadline

    /// 22 pt Semibold New York serif (Today summary title and diagnosis heading).
    public static let displayCardTitle: Font = editorialHeadline

    /// 20 pt Semibold SF Pro (section headings).
    public static let uiSectionHead: Font = sectionHeader

    /// 17 pt Regular SF Pro (chat messages, care steps, room memories).
    public static let uiBody: Font = chatBody

    /// 15 pt Semibold SF Pro (chips and secondary interactive labels).
    public static let uiButton: Font = .system(.subheadline, design: .default).weight(.semibold)

    /// 13 pt Regular SF Pro (timestamps, logged notes, source footnotes).
    public static let uiCaption: Font = captionTabular

    /// 11 pt Medium SF Pro (tab bar labels and compact tags).
    public static let uiPill: Font = .system(.caption2, design: .default).weight(.medium)
}

/// Configures native UIKit navigation bar appearances with Apple `New York` serif large titles.
public enum SaviaNavigationAppearance {
    /// Applies New York 34 pt Bold large titles in Savia primary ink (`#1C1B19`)
    /// and Botanical Sage tint across `UINavigationBar` instances.
    @MainActor
    public static func configureSerifLargeTitles() {
        #if canImport(UIKit)
        let inkColor = uiColor(from: SaviaColors.Hex.inkPrimary)
        let sageColor = uiColor(from: SaviaColors.Hex.sagePrimary)
        let largeTitleFont = serifUIFont(size: 34, weight: .bold, relativeTo: .largeTitle, maximumPointSize: 44)
        let inlineTitleFont = UIFont.preferredFont(forTextStyle: .headline)

        let standard = UINavigationBarAppearance()
        standard.configureWithDefaultBackground()
        standard.largeTitleTextAttributes = [
            .font: largeTitleFont,
            .foregroundColor: inkColor
        ]
        standard.titleTextAttributes = [
            .font: inlineTitleFont,
            .foregroundColor: inkColor
        ]

        let scrollEdge = UINavigationBarAppearance()
        scrollEdge.configureWithTransparentBackground()
        scrollEdge.largeTitleTextAttributes = [
            .font: largeTitleFont,
            .foregroundColor: inkColor
        ]
        scrollEdge.titleTextAttributes = [
            .font: inlineTitleFont,
            .foregroundColor: inkColor
        ]

        let appearance = UINavigationBar.appearance()
        appearance.standardAppearance = standard
        appearance.scrollEdgeAppearance = scrollEdge
        appearance.compactAppearance = standard
        appearance.tintColor = sageColor
        #endif
    }

    #if canImport(UIKit)
    /// Builds a Dynamic Type–scaled New York serif `UIFont` with safe fallback.
    @MainActor
    public static func serifUIFont(
        size: CGFloat,
        weight: UIFont.Weight,
        relativeTo textStyle: UIFont.TextStyle,
        maximumPointSize: CGFloat? = nil
    ) -> UIFont {
        let baseSystem = UIFont.systemFont(ofSize: size, weight: weight)
        let serifFont: UIFont
        if let descriptor = baseSystem.fontDescriptor.withDesign(.serif) {
            serifFont = UIFont(descriptor: descriptor, size: size)
        } else {
            serifFont = baseSystem
        }
        let metrics = UIFontMetrics(forTextStyle: textStyle)
        if let maximumPointSize {
            return metrics.scaledFont(for: serifFont, maximumPointSize: maximumPointSize)
        }
        return metrics.scaledFont(for: serifFont)
    }

    private static func uiColor(from hex: UInt32) -> UIColor {
        UIColor(
            red: CGFloat((hex >> 16) & 0xFF) / 255.0,
            green: CGFloat((hex >> 8) & 0xFF) / 255.0,
            blue: CGFloat(hex & 0xFF) / 255.0,
            alpha: 1.0
        )
    }
    #endif
}

public extension View {
    /// Applies tabular numerals (`SF Pro` monospaced digits) for water amounts, counts, and dates.
    func saviaTabularNumerals() -> some View {
        self.monospacedDigit()
    }
}
