import CoreDomain
import DesignSystem
import SwiftUI
import Testing

@Suite("DesignSystem Tests")
struct DesignSystemTests {
    @Test("Color hex tokens match Savia Clean White Liquid Glass specification verbatim")
    func canonicalColorTokens() {
        #expect(SaviaColors.Hex.canvasCeramic == 0xF8F7F4)
        #expect(SaviaColors.Hex.surfaceCard == 0xFFFFFF)
        #expect(SaviaColors.Hex.surfaceRecessed == 0xF2EFE9)
        #expect(SaviaColors.Hex.borderDivider == 0xE6E2DA)
        #expect(SaviaColors.Hex.inkPrimary == 0x1C1B19)
        #expect(SaviaColors.Hex.inkSecondary == 0x5E5A53)
        #expect(SaviaColors.Hex.waterPrimary == 0x2568B0)
        #expect(SaviaColors.Hex.sagePrimary == 0x3F7354)
        #expect(SaviaColors.Hex.terracottaPrimary == 0xC2593F)
        #expect(SaviaColors.Hex.ochrePrimary == 0xB87D23)
    }

    @Test("Spacing grid and chrome safe insets follow design specification")
    func spacingAndRadiiMetrics() {
        #expect(SaviaSpacing.xs == 4)
        #expect(SaviaSpacing.sm == 8)
        #expect(SaviaSpacing.md == 12)
        #expect(SaviaSpacing.lg == 16)
        #expect(SaviaSpacing.splitBarBottomInset == 102)
        #expect(SaviaSpacing.composerBottomInset == 84)
    }

    @MainActor
    @Test("Liquid Glass wrappers and calm consumer components instantiate cleanly")
    func componentsInstantiateCleanly() {
        _ = SaviaGlassCapsule { Text("Plants") }
        _ = SaviaGlassCard { Text("Today") }
        _ = SaviaWhiteCard { Text("Living Room") }
        _ = SaviaFloatingBar { Text("Plants") }
        _ = SaviaGlassClearPill { Text("Bright indirect light") }
        _ = SaviaStatusBadge(status: .healthy, language: .en)
        _ = SaviaStatusBadge(status: .actionNeeded, language: .pl)
        _ = SaviaPlantAvatar(imageData: nil, size: 52)
        _ = SaviaPrimaryButton("Save to Living Room", tone: .sage) {}
        _ = SaviaSecondaryButton("Save & add another") {}
        _ = SaviaRoomChip(title: "Living Room", count: 3, isSelected: true) {}
        _ = SaviaFlowLayout {
            Text("Watered 500 ml")
            Text("Still damp")
        }
    }
}
