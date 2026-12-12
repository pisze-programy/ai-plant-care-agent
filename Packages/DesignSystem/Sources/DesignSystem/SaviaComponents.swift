import CoreDomain
import SwiftUI

/// Calm semantic plant health badge using only the four approved muted brand colors.
public struct SaviaStatusBadge: View {
    private let status: PlantHealthStatus
    private let language: AppLanguage

    public init(status: PlantHealthStatus, language: AppLanguage = .en) {
        self.status = status
        self.language = language
    }

    public var body: some View {
        HStack(spacing: SaviaSpacing.xs) {
            Circle()
                .fill(foregroundColor)
                .frame(width: 6, height: 6)
            Text(status.consumerLabel(in: language))
                .font(SaviaTypography.uiPill)
                .foregroundStyle(foregroundColor)
                .lineLimit(1)
                .minimumScaleFactor(0.9)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(backgroundColor, in: Capsule())
        .accessibilityElement(children: .combine)
    }

    private var foregroundColor: Color {
        switch status {
        case .healthy: return SaviaColors.sageText
        case .watch: return SaviaColors.ochreText
        case .actionNeeded: return SaviaColors.waterPrimary
        case .urgent: return SaviaColors.terracottaText
        }
    }

    private var backgroundColor: Color {
        switch status {
        case .healthy: return SaviaColors.sageTint
        case .watch: return SaviaColors.ochreTint
        case .actionNeeded: return SaviaColors.waterTint
        case .urgent: return SaviaColors.terracottaTint
        }
    }
}

/// Rounded plant photo thumbnail backed by `SaviaPhoto` with a quiet neutral leaf fallback.
public struct SaviaPlantAvatar: View {
    private let imageData: Data?
    private let bundledPhoto: SaviaBundledPhoto?
    private let size: CGFloat
    private let cornerRadius: CGFloat
    private let tightCrop: Bool
    private let accessibilityLabelText: String?

    public init(
        imageData: Data? = nil,
        bundledPhoto: SaviaBundledPhoto? = nil,
        size: CGFloat = 52,
        cornerRadius: CGFloat = SaviaRadius.thumb,
        tightCrop: Bool = true,
        accessibilityLabel: String? = nil
    ) {
        self.imageData = imageData
        self.bundledPhoto = bundledPhoto
        self.size = size
        self.cornerRadius = cornerRadius
        self.tightCrop = tightCrop
        self.accessibilityLabelText = accessibilityLabel
    }

    public var body: some View {
        SaviaPhoto(
            imageData: imageData,
            fallback: bundledPhoto,
            cornerRadius: cornerRadius,
            showsBorder: true,
            tightCrop: tightCrop,
            accessibilityLabel: accessibilityLabelText
        )
        .frame(width: size, height: size)
    }
}

/// Primary filled 52 pt capsule button. Defaults to Botanical Sage (`#3F7354`);
/// use `.water` (Cobalt `#2568B0`) strictly for watering actions.
/// Scales smoothly to `0.9` to accommodate longer Polish button labels cleanly.
public struct SaviaPrimaryButton: View {
    public enum Tone: Sendable {
        case sage
        case water
        case destructive
    }

    private let title: String
    private let systemImage: String?
    private let tone: Tone
    private let isFullWidth: Bool
    private let action: () -> Void

    public init(
        _ title: String,
        systemImage: String? = nil,
        tone: Tone = .sage,
        isFullWidth: Bool = true,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.systemImage = systemImage
        self.tone = tone
        self.isFullWidth = isFullWidth
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            HStack(spacing: SaviaSpacing.sm) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(SaviaTypography.rowTitle)
                }
                Text(title)
                    .font(SaviaTypography.rowTitle)
                    .lineLimit(1)
                    .minimumScaleFactor(0.9)
            }
            .foregroundStyle(Color.white)
            .frame(maxWidth: isFullWidth ? .infinity : nil)
            .frame(minHeight: 52)
            .padding(.horizontal, SaviaSpacing.xl)
            .background(fillColor, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private var fillColor: Color {
        switch tone {
        case .sage: return SaviaColors.sagePrimary
        case .water: return SaviaColors.waterPrimary
        case .destructive: return SaviaColors.terracottaPrimary
        }
    }
}

/// Secondary recessed 52 pt warm-ceramic capsule button (e.g. "Save & add another").
/// Renders with flat recessed fill and no stroke in standard mode.
public struct SaviaSecondaryButton: View {
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    private let title: String
    private let systemImage: String?
    private let isFullWidth: Bool
    private let action: () -> Void

    public init(
        _ title: String,
        systemImage: String? = nil,
        isFullWidth: Bool = true,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.systemImage = systemImage
        self.isFullWidth = isFullWidth
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            HStack(spacing: SaviaSpacing.sm) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(SaviaTypography.rowTitle)
                }
                Text(title)
                    .font(SaviaTypography.rowTitle)
                    .lineLimit(1)
                    .minimumScaleFactor(0.9)
            }
            .foregroundStyle(SaviaColors.inkPrimary)
            .frame(maxWidth: isFullWidth ? .infinity : nil)
            .frame(minHeight: 52)
            .padding(.horizontal, SaviaSpacing.xl)
            .background(SaviaColors.surfaceRecessed, in: Capsule())
            .overlay {
                if colorSchemeContrast == .increased {
                    Capsule()
                        .strokeBorder(SaviaColors.borderDivider, lineWidth: 1)
                }
            }
        }
        .buttonStyle(.plain)
    }
}

/// Selectable 36 pt room pill used in Camera Add ("Where does it live?") and room filters.
/// Unselected uses crisp white + 0.5 pt hairline; selected uses Botanical Sage + checkmark.
public struct SaviaRoomChip: View {
    private let title: String
    private let count: Int?
    private let isSelected: Bool
    private let showsCheckmarkWhenSelected: Bool
    private let action: () -> Void

    public init(
        title: String,
        count: Int? = nil,
        isSelected: Bool,
        showsCheckmarkWhenSelected: Bool = true,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.count = count
        self.isSelected = isSelected
        self.showsCheckmarkWhenSelected = showsCheckmarkWhenSelected
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if isSelected && showsCheckmarkWhenSelected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 12, weight: .semibold))
                }
                Text(title)
                    .font(SaviaTypography.uiButton)
                    .lineLimit(1)
                    .minimumScaleFactor(0.9)
                if let count {
                    Text("\(count)")
                        .font(SaviaTypography.captionTabular)
                        .opacity(0.8)
                }
            }
            .foregroundStyle(isSelected ? Color.white : SaviaColors.inkPrimary)
            .padding(.horizontal, 14)
            .frame(minHeight: 36)
            .background(
                isSelected ? SaviaColors.sagePrimary : SaviaColors.surfaceCard,
                in: Capsule()
            )
            .overlay {
                if !isSelected {
                    Capsule()
                        .strokeBorder(SaviaColors.borderDivider, lineWidth: 0.5)
                }
            }
        }
        .buttonStyle(.plain)
    }
}

/// Multi-line wrapping layout ensuring Polish chips and Accessibility sizes never clip.
public struct SaviaFlowLayout: Layout {
    private let horizontalSpacing: CGFloat
    private let verticalSpacing: CGFloat

    public init(
        horizontalSpacing: CGFloat = SaviaSpacing.sm,
        verticalSpacing: CGFloat = SaviaSpacing.sm
    ) {
        self.horizontalSpacing = horizontalSpacing
        self.verticalSpacing = verticalSpacing
    }

    public func sizeThatFits(
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) -> CGSize {
        let maxWidth = proposal.width ?? .greatestFiniteMagnitude
        let rows = computeRows(maxWidth: maxWidth, subviews: subviews)
        let totalHeight = rows.reduce(CGFloat(0)) { partial, row in
            partial + row.height
        } + CGFloat(max(0, rows.count - 1)) * verticalSpacing
        let maxRowWidth = rows.map(\.width).max() ?? 0
        return CGSize(width: min(maxWidth, maxRowWidth), height: totalHeight)
    }

    public func placeSubviews(
        in bounds: CGRect,
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) {
        let rows = computeRows(maxWidth: bounds.width, subviews: subviews)
        var currentY = bounds.minY
        for row in rows {
            var currentX = bounds.minX
            for item in row.items {
                item.subview.place(
                    at: CGPoint(x: currentX, y: currentY),
                    proposal: ProposedViewSize(item.size)
                )
                currentX += item.size.width + horizontalSpacing
            }
            currentY += row.height + verticalSpacing
        }
    }

    private struct RowItem {
        let subview: LayoutSubview
        let size: CGSize
    }

    private struct Row {
        var items: [RowItem] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func computeRows(maxWidth: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = []
        var currentRow = Row()

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            let proposedWidth = currentRow.items.isEmpty
                ? size.width
                : currentRow.width + horizontalSpacing + size.width

            if !currentRow.items.isEmpty && proposedWidth > maxWidth {
                rows.append(currentRow)
                currentRow = Row(
                    items: [RowItem(subview: subview, size: size)],
                    width: size.width,
                    height: size.height
                )
            } else {
                currentRow.items.append(RowItem(subview: subview, size: size))
                currentRow.width = proposedWidth
                currentRow.height = max(currentRow.height, size.height)
            }
        }

        if !currentRow.items.isEmpty {
            rows.append(currentRow)
        }
        return rows
    }
}
