import SwiftUI

/// Native iOS 26 Liquid Glass capsule used for floating tab bars, composers, and headers.
/// Automatically falls back to opaque `#FFFFFF` with a `1 px` `#E6E2DA` border under Reduce Transparency.
public struct SaviaGlassCapsule<Content: View>: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    private let horizontalPadding: CGFloat
    private let verticalPadding: CGFloat
    private let content: Content

    public init(
        horizontalPadding: CGFloat = SaviaSpacing.lg,
        verticalPadding: CGFloat = SaviaSpacing.sm,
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
                .saviaFloatingShadow()
        } else {
            base
                .glassEffect(.regular, in: .capsule)
                .overlay(
                    Capsule()
                        .strokeBorder(SaviaColors.glassHairline, lineWidth: 1)
                )
                .saviaFloatingShadow()
        }
    }
}

/// Native iOS 26 Liquid Glass container card for floating panels and modal sheets.
/// Falls back to opaque `#FFFFFF` + `1 px` `#E6E2DA` border when Reduce Transparency is active.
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
                .saviaFloatingShadow()
        } else {
            base
                .glassEffect(.regular, in: .rect(cornerRadius: cornerRadius))
                .overlay(
                    shape.strokeBorder(SaviaColors.glassHairline, lineWidth: 1)
                )
                .saviaFloatingShadow()
        }
    }
}

/// Crisp pure white (`#FFFFFF`) card for primary reading content (rooms, chat bubbles, care journals).
/// Intentionally keeps content free of glass blur per iOS 26 HIG.
public struct SaviaWhiteCard<Content: View>: View {
    private let cornerRadius: CGFloat
    private let padding: CGFloat
    private let content: Content

    public init(
        cornerRadius: CGFloat = SaviaRadius.lg,
        padding: CGFloat = SaviaSpacing.lg,
        @ViewBuilder content: () -> Content
    ) {
        self.cornerRadius = cornerRadius
        self.padding = padding
        self.content = content()
    }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .padding(padding)
            .background(SaviaColors.surfaceCard, in: shape)
            .overlay(
                shape.strokeBorder(SaviaColors.borderDivider, lineWidth: 1)
            )
            .saviaCardShadow()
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

/// Clear translucent Liquid Glass pill for light captions floating over room photographs.
/// Respects Reduce Transparency with an opaque `#FFFFFF` + `#E6E2DA` border fallback.
public struct SaviaGlassClearPill<Content: View>: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    private let content: Content

    public init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    public var body: some View {
        let base = content
            .padding(.horizontal, SaviaSpacing.md)
            .padding(.vertical, 6)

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
                .overlay(
                    Capsule()
                        .strokeBorder(SaviaColors.glassSpecular.opacity(0.6), lineWidth: 1)
                )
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
}
