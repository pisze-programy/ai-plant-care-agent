import CoreDomain
import CoreGraphics
import ImageIO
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
        case .healthy: return SaviaColors.sagePrimary
        case .watch: return SaviaColors.ochrePrimary
        case .actionNeeded: return SaviaColors.waterPrimary
        case .urgent: return SaviaColors.terracottaPrimary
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

/// Rounded plant photo thumbnail with a calm botanical fallback when no image is loaded yet.
public struct SaviaPlantAvatar: View {
    private let imageData: Data?
    private let size: CGFloat
    private let cornerRadius: CGFloat
    private let accessibilityLabelText: String?

    public init(
        imageData: Data? = nil,
        size: CGFloat = 52,
        cornerRadius: CGFloat = SaviaRadius.sm,
        accessibilityLabel: String? = nil
    ) {
        self.imageData = imageData
        self.size = size
        self.cornerRadius = cornerRadius
        self.accessibilityLabelText = accessibilityLabel
    }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        Group {
            if let cgImage = decodeCGImage(from: imageData) {
                Image(decorative: cgImage, scale: 1.0)
                    .resizable()
                    .scaledToFill()
            } else {
                ZStack {
                    SaviaColors.sageTint
                    Image(systemName: "leaf.fill")
                        .font(.system(size: max(16, size * 0.38), weight: .medium))
                        .foregroundStyle(SaviaColors.sagePrimary)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(shape)
        .overlay(
            shape.strokeBorder(SaviaColors.borderDivider, lineWidth: 1)
        )
        .accessibilityLabel(accessibilityLabelText ?? "")
    }

    private func decodeCGImage(from data: Data?) -> CGImage? {
        guard let data,
              let source = CGImageSourceCreateWithData(data as CFData, nil) else {
            return nil
        }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }
}

/// Primary filled consumer button supporting Cobalt (watering) and Botanical Sage (save/confirm).
/// Scales down smoothly to `0.9` to accommodate longer Polish button labels cleanly.
public struct SaviaPrimaryButton: View {
    public enum Tone: Sendable {
        case water
        case sage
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
        tone: Tone = .water,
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
                        .font(SaviaTypography.uiButton)
                }
                Text(title)
                    .font(SaviaTypography.uiButton)
                    .lineLimit(1)
                    .minimumScaleFactor(0.9)
            }
            .foregroundStyle(Color.white)
            .frame(maxWidth: isFullWidth ? .infinity : nil)
            .padding(.horizontal, SaviaSpacing.lg)
            .padding(.vertical, 13)
            .background(fillColor, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private var fillColor: Color {
        switch tone {
        case .water: return SaviaColors.waterPrimary
        case .sage: return SaviaColors.sagePrimary
        case .destructive: return SaviaColors.terracottaPrimary
        }
    }
}

/// Secondary recessed warm-ceramic pill button (e.g. "Save & add another").
public struct SaviaSecondaryButton: View {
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
                        .font(SaviaTypography.uiButton)
                }
                Text(title)
                    .font(SaviaTypography.uiButton)
                    .lineLimit(1)
                    .minimumScaleFactor(0.9)
            }
            .foregroundStyle(SaviaColors.inkPrimary)
            .frame(maxWidth: isFullWidth ? .infinity : nil)
            .padding(.horizontal, SaviaSpacing.lg)
            .padding(.vertical, 13)
            .background(SaviaColors.surfaceRecessed, in: Capsule())
            .overlay(
                Capsule()
                    .strokeBorder(SaviaColors.borderDivider, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }
}

/// Selectable room pill used in Camera Add ("Where does it live?") and room filters.
public struct SaviaRoomChip: View {
    private let title: String
    private let count: Int?
    private let isSelected: Bool
    private let action: () -> Void

    public init(
        title: String,
        count: Int? = nil,
        isSelected: Bool,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.count = count
        self.isSelected = isSelected
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(title)
                    .font(SaviaTypography.uiButton)
                    .lineLimit(1)
                    .minimumScaleFactor(0.9)
                if let count {
                    Text("\(count)")
                        .font(SaviaTypography.uiCaption)
                        .saviaTabularNumerals()
                        .opacity(0.8)
                }
            }
            .foregroundStyle(isSelected ? Color.white : SaviaColors.inkPrimary)
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(
                isSelected ? SaviaColors.sagePrimary : SaviaColors.surfaceRecessed,
                in: Capsule()
            )
            .overlay(
                Capsule()
                    .strokeBorder(
                        isSelected ? Color.clear : SaviaColors.borderDivider,
                        lineWidth: 1
                    )
            )
        }
        .buttonStyle(.plain)
    }
}

/// Multi-line wrapping layout ensuring Polish quick chips and Accessibility sizes never clip.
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
