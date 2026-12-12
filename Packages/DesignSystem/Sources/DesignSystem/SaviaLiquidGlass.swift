import SwiftUI

/// Elevation L2: Native iOS 26 Liquid Glass capsule for floating tab bars, composers, and controls.
/// Renders authentic `.glassEffect` with zero custom stroke or shadow overlays.
/// Falls back to opaque `#FFFFFF` with a `1 pt` `#E6E2DA` border under Reduce Transparency.
public struct SaviaGlassCapsule<Content: View>: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    private let horizontalPadding: CGFloat
    private let verticalPadding: CGFloat
    private let isInteractive: Bool
    private let content: Content

    public init(
        horizontalPadding: CGFloat = SaviaSpacing.lg,
        verticalPadding: CGFloat = SaviaSpacing.sm,
        isInteractive: Bool = true,
        @ViewBuilder content: () -> Content
    ) {
        self.horizontalPadding = horizontalPadding
        self.verticalPadding = verticalPadding
        self.isInteractive = isInteractive
        self.content = content()
    }

    public var body: some View {
        let base = content
            .padding(.horizontal, horizontalPadding)
            .padding(.vertical, verticalPadding)

        if reduceTransparency {
            base
                .background(SaviaColors.surfaceCard, in: Capsule())
                .overlay(
                    Capsule()
                        .strokeBorder(SaviaColors.borderDivider, lineWidth: 1)
                )
        } else {
            base
                .glassEffect(isInteractive ? .regular.interactive() : .regular, in: .capsule)
        }
    }
}

/// Elevation L2: Native iOS 26 Liquid Glass circle for camera orb and floating toolbar buttons.
/// Uses optional glass tint (e.g. `SaviaColors.sage` for Camera) with zero custom stroke or shadow.
/// Falls back to an opaque surface under Reduce Transparency.
public struct SaviaGlassCircle<Content: View>: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    private let diameter: CGFloat
    private let tint: Color?
    private let isInteractive: Bool
    private let content: Content

    public init(
        diameter: CGFloat = SaviaSpacing.minTouchTarget,
        tint: Color? = nil,
        isInteractive: Bool = true,
        @ViewBuilder content: () -> Content
    ) {
        self.diameter = diameter
        self.tint = tint
        self.isInteractive = isInteractive
        self.content = content()
    }

    public var body: some View {
        let base = content
            .frame(width: diameter, height: diameter)

        if reduceTransparency {
            base
                .background(tint ?? SaviaColors.surfaceCard, in: Circle())
                .overlay {
                    if tint == nil {
                        Circle()
                            .strokeBorder(SaviaColors.borderDivider, lineWidth: 1)
                    }
                }
        } else {
            base
                .glassEffect(glassStyle, in: .circle)
        }
    }

    private var glassStyle: Glass {
        var style: Glass = .regular
        if let tint {
            style = style.tint(tint)
        }
        if isInteractive {
            style = style.interactive()
        }
        return style
    }
}

/// Elevation L2: Native iOS 26 Liquid Glass container card for floating glass overlays.
/// Falls back to opaque `#FFFFFF` + `1 pt` `#E6E2DA` border when Reduce Transparency is active.
public struct SaviaGlassCard<Content: View>: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    private let cornerRadius: CGFloat
    private let padding: CGFloat
    private let content: Content

    public init(
        cornerRadius: CGFloat = SaviaRadius.xl,
        padding: CGFloat = SaviaSpacing.lg,
        @ViewBuilder content: () -> Content
    ) {
        self.cornerRadius = cornerRadius
        self.padding = padding
        self.content = content()
    }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let base = content.padding(padding)

        if reduceTransparency {
            base
                .background(SaviaColors.surfaceCard, in: shape)
                .overlay(
                    shape.strokeBorder(SaviaColors.borderDivider, lineWidth: 1)
                )
        } else {
            base
                .glassEffect(.regular, in: .rect(cornerRadius: cornerRadius))
        }
    }
}

/// Elevation L1: Pure white (`#FFFFFF`) content card with shadow ONLY in standard mode.
/// Applies a `1 pt` `#E6E2DA` border ONLY under Reduce Transparency or Increased Contrast.
public struct SaviaWhiteCard<Content: View>: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    private let cornerRadius: CGFloat
    private let padding: CGFloat
    private let clipsContent: Bool
    private let content: Content

    public init(
        cornerRadius: CGFloat = SaviaRadius.card,
        padding: CGFloat = SaviaSpacing.lg,
        clipsContent: Bool = false,
        @ViewBuilder content: () -> Content
    ) {
        self.cornerRadius = cornerRadius
        self.padding = padding
        self.clipsContent = clipsContent
        self.content = content()
    }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let usesBorderFallback = reduceTransparency || colorSchemeContrast == .increased

        cardSurface(shape: shape)
            .overlay {
                if usesBorderFallback {
                    shape.strokeBorder(SaviaColors.borderDivider, lineWidth: 1)
                }
            }
            .shadow(
                color: usesBorderFallback ? .clear : SaviaColors.cardShadow,
                radius: 14,
                x: 0,
                y: 4
            )
    }

    @ViewBuilder
    private func cardSurface(shape: RoundedRectangle) -> some View {
        let filled = content
            .padding(padding)
            .background(SaviaColors.surfaceCard, in: shape)

        if clipsContent {
            filled.clipShape(shape)
        } else {
            filled
        }
    }
}

/// Groups adjacent floating Liquid Glass chrome (e.g. 3-tab capsule + circular Camera orb)
/// inside a single iOS 26 `GlassEffectContainer` render pass.
public struct SaviaFloatingBar<Content: View>: View {
    private let spacing: CGFloat
    private let content: Content

    public init(
        spacing: CGFloat = SaviaSpacing.md,
        @ViewBuilder content: () -> Content
    ) {
        self.spacing = spacing
        self.content = content()
    }

    public var body: some View {
        GlassEffectContainer(spacing: spacing) {
            HStack(spacing: spacing) {
                content
            }
        }
    }
}

/// Elevation L2: Clear translucent Liquid Glass pill exclusively for labels floating over photographs.
/// Renders authentic `.glassEffect(.clear, in: .capsule)` with zero custom borders or shadows.
/// Respects Reduce Transparency with an opaque `#FFFFFF` + `1 pt` `#E6E2DA` border fallback.
public struct SaviaGlassClearPill<Content: View>: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    private let horizontalPadding: CGFloat
    private let verticalPadding: CGFloat
    private let content: Content

    public init(
        horizontalPadding: CGFloat = SaviaSpacing.md,
        verticalPadding: CGFloat = 6,
        @ViewBuilder content: () -> Content
    ) {
        self.horizontalPadding = horizontalPadding
        self.verticalPadding = verticalPadding
        self.content = content()
    }

    public var body: some View {
        let base = content
            .padding(.horizontal, horizontalPadding)
            .padding(.vertical, verticalPadding)

        if reduceTransparency {
            base
                .background(SaviaColors.surfaceCard, in: Capsule())
                .overlay(
                    Capsule()
                        .strokeBorder(SaviaColors.borderDivider, lineWidth: 1)
                )
        } else {
            base
                .glassEffect(.clear, in: .capsule)
        }
    }
}

public extension View {
    /// Attaches a native iOS 26 `.glassEffectID(_:in:)` for morphing transitions between floating controls.
    func saviaGlassMorphID<ID: Hashable & Sendable>(
        _ id: ID,
        in namespace: Namespace.ID
    ) -> some View {
        self.glassEffectID(id, in: namespace)
    }

    /// Applies native iOS 26 soft scroll-edge transitions instead of manual gradient strips.
    func saviaSoftScrollEdge(for edges: Edge.Set = .bottom) -> some View {
        self.scrollEdgeEffectStyle(.soft, for: edges)
    }
}
