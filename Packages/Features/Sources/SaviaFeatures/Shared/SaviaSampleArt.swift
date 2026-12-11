import CoreDomain
import CoreGraphics
import DesignSystem
import Foundation
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

/// Calm botanical sample presets used when testing camera onboarding & chat photos in Simulator.
public enum SamplePlantPhotoPreset: String, CaseIterable, Identifiable, Sendable {
    case fiddleLeafFig
    case floorMonstera
    case pearlEcheveria
    case calathea
    case blurryTestShot

    public var id: String { rawValue }

    /// Deterministic hint passed to `PhotoIngestRequest.sampleHint` in mock/simulator builds.
    public var sampleHint: String {
        switch self {
        case .fiddleLeafFig: return "ficus"
        case .floorMonstera: return "monstera"
        case .pearlEcheveria: return "echeveria"
        case .calathea: return "calathea"
        case .blurryTestShot: return "blurry"
        }
    }

    public func title(in language: AppLanguage) -> String {
        switch (self, language) {
        case (.fiddleLeafFig, .en): return "Fiddle Leaf Fig"
        case (.fiddleLeafFig, .pl): return "Fikus lirolistny"
        case (.floorMonstera, .en): return "Floor Monstera"
        case (.floorMonstera, .pl): return "Duża Monstera"
        case (.pearlEcheveria, .en): return "Pearl Echeveria"
        case (.pearlEcheveria, .pl): return "Eszeweria perłowa"
        case (.calathea, .en): return "Calathea"
        case (.calathea, .pl): return "Kalatea"
        case (.blurryTestShot, .en): return "Blurry photo"
        case (.blurryTestShot, .pl): return "Nieostre zdjęcie"
        }
    }

    /// Maps an existing plant to a species-matched Simulator sample preset.
    public static func matching(plant: PlantRecord?) -> SamplePlantPhotoPreset {
        guard let plant else { return .floorMonstera }
        let combined = "\(plant.nickname) \(plant.speciesCommon ?? "") \(plant.speciesScientific ?? "")".lowercased()
        if combined.contains("ficus") || combined.contains("fikus") || combined.contains("fiddle") {
            return .fiddleLeafFig
        }
        if combined.contains("echeveria") || combined.contains("succulent") || combined.contains("eszewe") {
            return .pearlEcheveria
        }
        if combined.contains("calathea") || combined.contains("kalatea") {
            return .calathea
        }
        return .floorMonstera
    }

    /// Generates genuine compressed JPEG bytes via CoreGraphics + ImageIO for realistic local pipeline testing.
    public func makeSampleJPEGData() -> Data {
        if self == .blurryTestShot {
            return Data("BLURRY_PHOTO_SAMPLE".utf8)
        }
        let width = 720
        let height = 960
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return Data()
        }

        // Warm ceramic studio backdrop
        context.setFillColor(red: 0.965, green: 0.953, blue: 0.933, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))

        // Soft sunlit floor shelf
        context.setFillColor(red: 0.895, green: 0.855, blue: 0.796, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: 260))

        // Ceramic or terracotta pot
        switch self {
        case .pearlEcheveria:
            context.setFillColor(red: 0.761, green: 0.349, blue: 0.247, alpha: 1)
            context.fillEllipse(in: CGRect(x: 240, y: 180, width: 240, height: 180))
            context.setFillColor(red: 0.38, green: 0.56, blue: 0.45, alpha: 1)
            for idx in 0 ..< 8 {
                let angle = Double(idx) * (.pi / 4.0)
                let cx = 360.0 + cos(angle) * 65.0
                let cy = 410.0 + sin(angle) * 45.0
                context.fillEllipse(in: CGRect(x: cx - 55, y: cy - 35, width: 110, height: 70))
            }
        case .floorMonstera:
            context.setFillColor(red: 0.93, green: 0.91, blue: 0.87, alpha: 1)
            context.fill(CGRect(x: 245, y: 150, width: 230, height: 220))
            context.setFillColor(red: 0.247, green: 0.451, blue: 0.329, alpha: 1)
            context.fillEllipse(in: CGRect(x: 150, y: 400, width: 220, height: 260))
            context.fillEllipse(in: CGRect(x: 340, y: 440, width: 230, height: 270))
            context.fillEllipse(in: CGRect(x: 240, y: 540, width: 240, height: 240))
        case .calathea:
            context.setFillColor(red: 0.90, green: 0.87, blue: 0.82, alpha: 1)
            context.fill(CGRect(x: 260, y: 150, width: 200, height: 195))
            context.setFillColor(red: 0.22, green: 0.42, blue: 0.31, alpha: 1)
            context.fillEllipse(in: CGRect(x: 165, y: 390, width: 170, height: 260))
            context.fillEllipse(in: CGRect(x: 385, y: 390, width: 170, height: 260))
            context.setFillColor(red: 0.36, green: 0.56, blue: 0.43, alpha: 1)
            context.fillEllipse(in: CGRect(x: 270, y: 450, width: 180, height: 270))
        case .fiddleLeafFig, .blurryTestShot:
            context.setFillColor(red: 0.92, green: 0.90, blue: 0.86, alpha: 1)
            context.fill(CGRect(x: 255, y: 140, width: 210, height: 210))
            context.setFillColor(red: 0.41, green: 0.32, blue: 0.24, alpha: 1)
            context.fill(CGRect(x: 350, y: 340, width: 20, height: 220))
            context.setFillColor(red: 0.247, green: 0.451, blue: 0.329, alpha: 1)
            context.fillEllipse(in: CGRect(x: 170, y: 460, width: 200, height: 220))
            context.fillEllipse(in: CGRect(x: 350, y: 490, width: 200, height: 220))
            context.fillEllipse(in: CGRect(x: 250, y: 610, width: 210, height: 210))
        }

        guard let cgImage = context.makeImage() else { return Data() }
        let mutableData = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            mutableData,
            UTType.jpeg.identifier as CFString,
            1,
            nil
        ) else {
            return Data()
        }
        let options: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: 0.78]
        CGImageDestinationAddImage(destination, cgImage, options as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return Data() }
        return mutableData as Data
    }
}

/// Renders warm, clean-white botanical artwork for plants and rooms when no camera photo is stored yet.
/// Matches the calm aesthetic of `docs/mockups/images/00-all-screens-overview.png`.
public struct BotanicalPortraitView: View {
    public enum Subject: Equatable, Sendable {
        case monstera
        case ficus
        case ficusHealthyLeaf
        case ficusYellowedLeaf
        case pothos
        case succulent
        case livingRoom
        case bedroom
        case genericPlant
    }

    private let subject: Subject
    private let imageData: Data?

    public init(subject: Subject, imageData: Data? = nil) {
        self.subject = subject
        self.imageData = imageData
    }

    public init(plant: PlantRecord, imageData: Data? = nil) {
        self.imageData = imageData
        let lowered = "\(plant.nickname) \(plant.speciesCommon ?? "") \(plant.speciesScientific ?? "")".lowercased()
        if lowered.contains("monstera") {
            self.subject = .monstera
        } else if lowered.contains("ficus") || lowered.contains("fikus") || lowered.contains("fiddle") {
            self.subject = .ficus
        } else if lowered.contains("pothos") || lowered.contains("epipremnum") {
            self.subject = .pothos
        } else if lowered.contains("echeveria") || lowered.contains("succulent") || lowered.contains("eszewe") {
            self.subject = .succulent
        } else {
            self.subject = .genericPlant
        }
    }

    public init(roomName: String, imageData: Data? = nil) {
        self.imageData = imageData
        let lowered = roomName.lowercased()
        if lowered.contains("bed") || lowered.contains("sypial") {
            self.subject = .bedroom
        } else {
            self.subject = .livingRoom
        }
    }

    public var body: some View {
        if let cgImage = decodeCGImage(from: imageData) {
            Image(decorative: cgImage, scale: 1.0)
                .resizable()
                .scaledToFill()
        } else {
            Canvas { ctx, size in
                drawBackground(in: ctx, size: size)
                drawSubject(in: ctx, size: size)
            }
        }
    }

    private func drawBackground(in ctx: GraphicsContext, size: CGSize) {
        let rect = CGRect(origin: .zero, size: size)
        switch subject {
        case .livingRoom, .bedroom:
            ctx.fill(Path(rect), with: .color(SaviaColors.surfaceWarmTint))
            let windowRect = CGRect(
                x: size.width * 0.14,
                y: size.height * 0.12,
                width: size.width * 0.34,
                height: size.height * 0.48
            )
            ctx.fill(Path(roundedRect: windowRect, cornerRadius: 8), with: .color(Color.white.opacity(0.85)))
            let floorRect = CGRect(x: 0, y: size.height * 0.68, width: size.width, height: size.height * 0.32)
            ctx.fill(Path(floorRect), with: .color(Color(saviaHex: 0xECE5DA)))
        case .ficusHealthyLeaf, .ficusYellowedLeaf:
            ctx.fill(Path(rect), with: .color(SaviaColors.surfaceRecessed))
        default:
            ctx.fill(Path(rect), with: .color(SaviaColors.surfaceWarmTint))
            let shelf = CGRect(x: 0, y: size.height * 0.72, width: size.width, height: size.height * 0.28)
            ctx.fill(Path(shelf), with: .color(Color(saviaHex: 0xEDE6DC)))
        }
    }

    private func drawSubject(in ctx: GraphicsContext, size: CGSize) {
        switch subject {
        case .monstera, .ficus, .ficusHealthyLeaf, .ficusYellowedLeaf:
            drawFoliageSubject(in: ctx, size: size)
        case .pothos, .succulent, .livingRoom, .bedroom, .genericPlant:
            drawCompanionAndRoomSubject(in: ctx, size: size)
        }
    }

    private func drawFoliageSubject(in ctx: GraphicsContext, size: CGSize) {
        let width = size.width
        let height = size.height
        switch subject {
        case .monstera:
            drawPot(
                in: ctx,
                rect: CGRect(x: width * 0.33, y: height * 0.60, width: width * 0.34, height: height * 0.28),
                color: .white
            )
            drawLeaf(
                in: ctx,
                rect: CGRect(x: width * 0.18, y: height * 0.22, width: width * 0.34, height: height * 0.34),
                color: SaviaColors.sagePrimary
            )
            drawLeaf(
                in: ctx,
                rect: CGRect(x: width * 0.46, y: height * 0.18, width: width * 0.36, height: height * 0.36),
                color: Color(saviaHex: 0x2F5C42)
            )
            drawLeaf(
                in: ctx,
                rect: CGRect(x: width * 0.32, y: height * 0.32, width: width * 0.36, height: height * 0.32),
                color: SaviaColors.sagePrimary
            )
        case .ficus:
            drawPot(
                in: ctx,
                rect: CGRect(x: width * 0.34, y: height * 0.62, width: width * 0.32, height: height * 0.26),
                color: Color(saviaHex: 0xEAE3D7)
            )
            let stem = CGRect(x: width * 0.48, y: height * 0.40, width: width * 0.04, height: height * 0.24)
            ctx.fill(Path(stem), with: .color(Color(saviaHex: 0x7A5E48)))
            drawLeaf(
                in: ctx,
                rect: CGRect(x: width * 0.20, y: height * 0.20, width: width * 0.32, height: height * 0.30),
                color: SaviaColors.sagePrimary
            )
            drawLeaf(
                in: ctx,
                rect: CGRect(x: width * 0.48, y: height * 0.24, width: width * 0.32, height: height * 0.30),
                color: Color(saviaHex: 0x356448)
            )
            drawLeaf(
                in: ctx,
                rect: CGRect(x: width * 0.33, y: height * 0.10, width: width * 0.34, height: height * 0.28),
                color: SaviaColors.sagePrimary
            )
        case .ficusHealthyLeaf:
            drawLeaf(
                in: ctx,
                rect: CGRect(x: width * 0.14, y: height * 0.16, width: width * 0.72, height: height * 0.68),
                color: SaviaColors.sagePrimary
            )
        case .ficusYellowedLeaf:
            drawLeaf(
                in: ctx,
                rect: CGRect(x: width * 0.14, y: height * 0.16, width: width * 0.72, height: height * 0.68),
                color: Color(saviaHex: 0x6F8C58)
            )
            drawLeaf(
                in: ctx,
                rect: CGRect(x: width * 0.50, y: height * 0.44, width: width * 0.34, height: height * 0.32),
                color: SaviaColors.ochrePrimary.opacity(0.85)
            )
            drawLeaf(
                in: ctx,
                rect: CGRect(x: width * 0.62, y: height * 0.56, width: width * 0.18, height: height * 0.18),
                color: SaviaColors.terracottaPrimary.opacity(0.8)
            )
        default:
            break
        }
    }

    private func drawCompanionAndRoomSubject(in ctx: GraphicsContext, size: CGSize) {
        let width = size.width
        let height = size.height
        switch subject {
        case .pothos:
            drawPot(
                in: ctx,
                rect: CGRect(x: width * 0.34, y: height * 0.52, width: width * 0.32, height: height * 0.26),
                color: .white
            )
            drawLeaf(
                in: ctx,
                rect: CGRect(x: width * 0.18, y: height * 0.36, width: width * 0.26, height: height * 0.22),
                color: SaviaColors.sagePrimary
            )
            drawLeaf(
                in: ctx,
                rect: CGRect(x: width * 0.54, y: height * 0.34, width: width * 0.26, height: height * 0.22),
                color: Color(saviaHex: 0x528862)
            )
            drawLeaf(
                in: ctx,
                rect: CGRect(x: width * 0.16, y: height * 0.62, width: width * 0.22, height: height * 0.20),
                color: SaviaColors.sagePrimary
            )
            drawLeaf(
                in: ctx,
                rect: CGRect(x: width * 0.60, y: height * 0.64, width: width * 0.22, height: height * 0.20),
                color: Color(saviaHex: 0x528862)
            )
        case .succulent:
            drawPot(
                in: ctx,
                rect: CGRect(x: width * 0.30, y: height * 0.56, width: width * 0.40, height: height * 0.30),
                color: SaviaColors.terracottaPrimary.opacity(0.85)
            )
            drawLeaf(
                in: ctx,
                rect: CGRect(x: width * 0.24, y: height * 0.34, width: width * 0.52, height: height * 0.28),
                color: Color(saviaHex: 0x5E8B73)
            )
            drawLeaf(
                in: ctx,
                rect: CGRect(x: width * 0.34, y: height * 0.28, width: width * 0.32, height: height * 0.22),
                color: Color(saviaHex: 0x79A68E)
            )
        case .livingRoom:
            drawPot(
                in: ctx,
                rect: CGRect(x: width * 0.24, y: height * 0.56, width: width * 0.14, height: height * 0.22),
                color: .white
            )
            drawLeaf(
                in: ctx,
                rect: CGRect(x: width * 0.18, y: height * 0.34, width: width * 0.26, height: height * 0.28),
                color: SaviaColors.sagePrimary
            )
            drawPot(
                in: ctx,
                rect: CGRect(x: width * 0.64, y: height * 0.50, width: width * 0.12, height: height * 0.28),
                color: Color(saviaHex: 0xE7DFD2)
            )
            drawLeaf(
                in: ctx,
                rect: CGRect(x: width * 0.58, y: height * 0.22, width: width * 0.24, height: height * 0.32),
                color: Color(saviaHex: 0x356448)
            )
        case .bedroom:
            drawPot(
                in: ctx,
                rect: CGRect(x: width * 0.54, y: height * 0.56, width: width * 0.16, height: height * 0.20),
                color: SaviaColors.terracottaPrimary.opacity(0.85)
            )
            drawLeaf(
                in: ctx,
                rect: CGRect(x: width * 0.48, y: height * 0.36, width: width * 0.28, height: height * 0.24),
                color: Color(saviaHex: 0x5E8B73)
            )
        case .genericPlant:
            drawPot(
                in: ctx,
                rect: CGRect(x: width * 0.34, y: height * 0.60, width: width * 0.32, height: height * 0.26),
                color: .white
            )
            drawLeaf(
                in: ctx,
                rect: CGRect(x: width * 0.28, y: height * 0.24, width: width * 0.44, height: height * 0.40),
                color: SaviaColors.sagePrimary
            )
        default:
            break
        }
    }

    private func drawPot(in ctx: GraphicsContext, rect: CGRect, color: Color) {
        let path = Path(roundedRect: rect, cornerRadius: rect.width * 0.18)
        ctx.fill(path, with: .color(color))
        ctx.stroke(path, with: .color(SaviaColors.borderDivider), lineWidth: 1)
    }

    private func drawLeaf(in ctx: GraphicsContext, rect: CGRect, color: Color) {
        ctx.fill(Path(ellipseIn: rect), with: .color(color))
    }

    private func decodeCGImage(from data: Data?) -> CGImage? {
        guard let data,
              let source = CGImageSourceCreateWithData(data as CFData, nil) else {
            return nil
        }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }
}
