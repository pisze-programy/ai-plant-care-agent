import CoreDomain
import DesignSystem
import Foundation
import ImageIO
import SwiftUI
import Testing
import UniformTypeIdentifiers

@Suite("DesignSystem Tests")
struct DesignSystemTests {
    @Test("Color hex tokens match Savia Clean White Liquid Glass specification verbatim")
    func canonicalColorTokens() {
        #expect(SaviaColors.Hex.canvasCeramic == 0xF8F7F4)
        #expect(SaviaColors.Hex.surfaceCard == 0xFFFFFF)
        #expect(SaviaColors.Hex.surfaceRecessed == 0xF2EFE9)
        #expect(SaviaColors.Hex.userBubble == 0xEDE9E2)
        #expect(SaviaColors.Hex.borderDivider == 0xE6E2DA)
        #expect(SaviaColors.Hex.inkPrimary == 0x1C1B19)
        #expect(SaviaColors.Hex.inkSecondary == 0x5E5A53)
        #expect(SaviaColors.Hex.inkTertiary == 0x736E66)
        #expect(SaviaColors.Hex.ochreText == 0x8F6115)
        #expect(SaviaColors.Hex.terracottaText == 0xA94A33)
        #expect(SaviaColors.Hex.sageText == 0x325E44)
        #expect(SaviaColors.Hex.waterPrimary == 0x2568B0)
        #expect(SaviaColors.Hex.sagePrimary == 0x3F7354)
        #expect(SaviaColors.Hex.terracottaPrimary == 0xC2593F)
        #expect(SaviaColors.Hex.ochrePrimary == 0xB87D23)
    }

    @Test("All semantic text tokens pass WCAG AA (>= 4.5:1) on pure white and warm ceramic surfaces")
    func semanticTextContrastMeetsWCAGAA() {
        let textTokens: [(name: String, hex: UInt32)] = [
            ("inkPrimary", SaviaColors.Hex.inkPrimary),
            ("inkSecondary", SaviaColors.Hex.inkSecondary),
            ("inkTertiary", SaviaColors.Hex.inkTertiary),
            ("ochreText", SaviaColors.Hex.ochreText),
            ("terracottaText", SaviaColors.Hex.terracottaText),
            ("sageText", SaviaColors.Hex.sageText)
        ]

        for token in textTokens {
            let onWhite = wcagContrastRatio(foreground: token.hex, background: SaviaColors.Hex.surfaceCard)
            let onCeramic = wcagContrastRatio(foreground: token.hex, background: SaviaColors.Hex.canvasCeramic)
            #expect(onWhite >= 4.5, "\(token.name) on #FFFFFF was \(onWhite)")
            #expect(onCeramic >= 4.5, "\(token.name) on #F8F7F4 was \(onCeramic)")
        }

        let whiteOnSage = wcagContrastRatio(
            foreground: SaviaColors.Hex.surfaceCard,
            background: SaviaColors.Hex.sagePrimary
        )
        let whiteOnCobalt = wcagContrastRatio(
            foreground: SaviaColors.Hex.surfaceCard,
            background: SaviaColors.Hex.waterPrimary
        )
        #expect(whiteOnSage >= 4.5)
        #expect(whiteOnCobalt >= 4.5)
    }

    @Test("Spacing grid and chrome safe insets follow design specification")
    func spacingAndRadiiMetrics() {
        #expect(SaviaSpacing.xs == 4)
        #expect(SaviaSpacing.sm == 8)
        #expect(SaviaSpacing.md == 12)
        #expect(SaviaSpacing.lg == 16)
        #expect(SaviaSpacing.xl == 20)
        #expect(SaviaSpacing.sectionGap == 32)
        #expect(SaviaSpacing.splitBarBottomInset == 102)
        #expect(SaviaSpacing.composerBottomInset == 84)
        #expect(SaviaRadius.card == 26)
        #expect(SaviaRadius.heroCard == 28)
    }

    @Test("All 14 bundled editorial photographs load cleanly from Bundle.module within 350 KB")
    func allFourteenBundledPhotosLoadCleanly() {
        let maxBudgetBytes = 350 * 1024
        #expect(SaviaBundledPhoto.allCases.count == 14)

        for photo in SaviaBundledPhoto.allCases {
            let url = SaviaBundledPhoto.resourceURL(for: photo)
            #expect(url != nil, "Missing resource URL for \(photo.rawValue)")

            let data = SaviaBundledPhoto.loadJPEGData(for: photo)
            #expect(data != nil, "Missing JPEG data for \(photo.rawValue)")
            guard let data else { continue }

            #expect(!data.isEmpty, "Empty JPEG data for \(photo.rawValue)")
            #expect(data.count <= maxBudgetBytes, "\(photo.rawValue) exceeded 350 KB: \(data.count) bytes")
            #expect(data.prefix(2) == Data([0xFF, 0xD8]), "\(photo.rawValue) does not start with JPEG SOI marker")

            let imageSource = CGImageSourceCreateWithData(data as CFData, nil)
            #expect(imageSource != nil, "CGImageSource failed for \(photo.rawValue)")
            if let imageSource {
                let uti = CGImageSourceGetType(imageSource) as String?
                #expect(uti == UTType.jpeg.identifier, "Unexpected UTI for \(photo.rawValue): \(uti ?? "nil")")
                let cgImage = CGImageSourceCreateImageAtIndex(imageSource, 0, nil)
                #expect(cgImage != nil, "CGImage decode failed for \(photo.rawValue)")
                if let cgImage {
                    #expect(cgImage.width > 0 && cgImage.height > 0)
                }
            }

            let platformImage = SaviaBundledPhoto.loadPlatformImage(for: photo)
            #expect(platformImage != nil, "Platform image load failed for \(photo.rawValue)")
        }
    }

    @Test("Species and room matchers resolve EN/PL names and return nil for unknown entries")
    func speciesAndRoomMatching() {
        #expect(SaviaBundledPhoto.forPlant(species: "Monstera deliciosa", nickname: nil) == .plantMonstera)
        #expect(SaviaBundledPhoto.forPlant(species: "Ficus lyrata", nickname: "Fikus lirolistny") == .plantFiddle)
        #expect(SaviaBundledPhoto.forPlant(species: "Epipremnum złociste", nickname: "Pothos") == .plantPothos)
        #expect(SaviaBundledPhoto.forPlant(species: nil, nickname: "Eszeweria perłowa") == .plantEcheveria)
        #expect(SaviaBundledPhoto.forPlant(species: "Calathea orbifolia", nickname: "Kalatea") == .plantCalathea)
        #expect(SaviaBundledPhoto.forPlant(species: "Sansevieria", nickname: "Wężownica") == .plantSnake)
        #expect(SaviaBundledPhoto.forPlant(species: "Boston Fern", nickname: "Unknown Plant") == nil)
        #expect(SaviaBundledPhoto.forPlant(species: nil, nickname: nil) == nil)

        #expect(SaviaBundledPhoto.forRoom(name: "Living Room") == .roomLiving)
        #expect(SaviaBundledPhoto.forRoom(name: "Salon") == .roomLiving)
        #expect(SaviaBundledPhoto.forRoom(name: "Bedroom") == .roomBedroom)
        #expect(SaviaBundledPhoto.forRoom(name: "Sypialnia") == .roomBedroom)
        #expect(SaviaBundledPhoto.forRoom(name: "Kitchen") == .roomKitchen)
        #expect(SaviaBundledPhoto.forRoom(name: "Kuchnia") == .roomKitchen)
        #expect(SaviaBundledPhoto.forRoom(name: "Balcony") == nil)
        #expect(SaviaBundledPhoto.forRoom(name: nil) == nil)
    }

    @MainActor
    @Test("Liquid Glass wrappers, SaviaPhoto, typography, and components instantiate cleanly")
    func componentsInstantiateCleanly() {
        SaviaNavigationAppearance.configureSerifLargeTitles()

        _ = SaviaGlassCapsule { Text("Plants") }
        _ = SaviaGlassCircle(diameter: 62, tint: SaviaColors.sagePrimary) {
            Image(systemName: "camera.fill")
        }
        _ = SaviaGlassCard { Text("Today") }
        _ = SaviaWhiteCard { Text("Living Room") }
        _ = SaviaWhiteCard(cornerRadius: SaviaRadius.heroCard, padding: 0, clipsContent: true) {
            SaviaPhoto(bundled: .roomLiving, showsBorder: false)
        }
        _ = SaviaFloatingBar { Text("Plants") }
        _ = SaviaGlassClearPill { Text("Living Room · 3") }
        _ = SaviaPhoto(bundled: .plantMonstera, cornerRadius: SaviaRadius.thumb)
        _ = SaviaPhoto(bundled: .plantFiddle, cornerRadius: SaviaRadius.thumb, tightCrop: true)
        _ = SaviaPhoto(source: .none, cornerRadius: SaviaRadius.thumb)
        _ = SaviaPhoto(imageData: SaviaBundledPhoto.plantFiddle.loadJPEGData())
        _ = SaviaStatusBadge(status: .healthy, language: .en)
        _ = SaviaStatusBadge(status: .actionNeeded, language: .pl)
        _ = SaviaPlantAvatar(imageData: nil, bundledPhoto: .plantMonstera, size: 52)
        _ = SaviaPrimaryButton("Save to Living Room") {}
        _ = SaviaPrimaryButton("Watered ~500 ml", tone: .water) {}
        _ = SaviaSecondaryButton("Save & add another") {}
        _ = SaviaRoomChip(title: "Living Room", count: 3, isSelected: true) {}
        _ = SaviaFlowLayout {
            Text("Watered 500 ml")
            Text("Still damp")
        }
        _ = ScrollView {
            Text("My Plants")
                .font(SaviaTypography.heroTitle)
            Text("Living Room")
                .font(SaviaTypography.sectionHeader)
            Text("Monstera")
                .font(SaviaTypography.rowTitle)
            Text("Soil looks balanced.")
                .font(SaviaTypography.chatBody)
            Text("Watered 3 days ago")
                .font(SaviaTypography.secondary)
            Text("Dec 11")
                .font(SaviaTypography.captionTabular)
        }
        .saviaSoftScrollEdge()
    }

    // MARK: - WCAG 2.1 Relative Luminance Math

    private func wcagContrastRatio(foreground: UInt32, background: UInt32) -> Double {
        let fgLuminance = relativeLuminance(hex: foreground)
        let bgLuminance = relativeLuminance(hex: background)
        let lighter = max(fgLuminance, bgLuminance)
        let darker = min(fgLuminance, bgLuminance)
        return (lighter + 0.05) / (darker + 0.05)
    }

    private func relativeLuminance(hex: UInt32) -> Double {
        let red = linearize(channel: Double((hex >> 16) & 0xFF) / 255.0)
        let green = linearize(channel: Double((hex >> 8) & 0xFF) / 255.0)
        let blue = linearize(channel: Double(hex & 0xFF) / 255.0)
        return 0.2126 * red + 0.7152 * green + 0.0722 * blue
    }

    private func linearize(channel: Double) -> Double {
        if channel <= 0.03928 {
            return channel / 12.92
        }
        return pow((channel + 0.055) / 1.055, 2.4)
    }
}
