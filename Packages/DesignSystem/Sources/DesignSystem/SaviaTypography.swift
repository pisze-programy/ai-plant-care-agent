import SwiftUI

/// Typography system pairing Apple `New York` serif headings with `SF Pro` UI copy.
/// Every style scales with Dynamic Type; numeric metrics adopt tabular digits via `.saviaTabularNumerals()`.
public enum SaviaTypography {
    /// 32 pt Semibold New York serif (`My Plants`, `Settings`).
    public static let displayPageTitle: Font = .system(.largeTitle, design: .serif).weight(.semibold)

    /// 27 pt Semibold New York serif (identified species heading in Camera Add sheet).
    public static let displaySpeciesTitle: Font = .system(.title, design: .serif).weight(.semibold)

    /// 21–23 pt Semibold New York serif (Language Picker sheet and Room Journal headers).
    public static let displaySheetTitle: Font = .system(.title2, design: .serif).weight(.semibold)

    /// 16–19 pt Semibold New York serif (Today summary title, diagnosis heading, plant names).
    public static let displayCardTitle: Font = .system(.headline, design: .serif).weight(.semibold)

    /// 13–14.5 pt Bold SF Pro (Room titles, Recent Care, Upcoming headings).
    public static let uiSectionHead: Font = .system(.subheadline, design: .default).weight(.bold)

    /// 13.5–14.5 pt Regular SF Pro (Chat messages, care steps, room memories).
    public static let uiBody: Font = .system(.subheadline, design: .default)

    /// 12.5–15 pt Semibold SF Pro (Primary pills, quick chips, step buttons).
    public static let uiButton: Font = .system(.subheadline, design: .default).weight(.semibold)

    /// 11–12.5 pt Medium SF Pro (Timestamps, logged whispers, helper notes).
    public static let uiCaption: Font = .system(.caption, design: .default).weight(.medium)

    /// 10–11.5 pt Semibold SF Pro (Status badges, upcoming dates, tab labels).
    public static let uiPill: Font = .system(.caption2, design: .default).weight(.semibold)
}

public extension View {
    /// Applies tabular numerals (`SF Pro` monospaced digits) for water amounts, counts, and dates.
    func saviaTabularNumerals() -> some View {
        self.monospacedDigit()
    }
}
