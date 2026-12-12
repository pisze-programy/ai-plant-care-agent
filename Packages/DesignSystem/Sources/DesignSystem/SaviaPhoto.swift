import CoreDomain
import CoreGraphics
import Foundation
import ImageIO
import SwiftUI
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// Bundled editorial botanical photographs shipped inside `DesignSystem`.
/// Replaces all procedural placeholder artwork with real Kinfolk-style photography.
public enum SaviaBundledPhoto: String, CaseIterable, Identifiable, Hashable, Sendable {
    case plantMonstera = "plant-monstera"
    case plantFiddle = "plant-fiddle"
    case plantPothos = "plant-pothos"
    case plantEcheveria = "plant-echeveria"
    case plantCalathea = "plant-calathea"
    case plantSnake = "plant-snake"
    case leafFicusHealthy = "leaf-ficus-healthy"
    case leafFicusYellowing = "leaf-ficus-yellowing"
    case roomLiving = "room-living"
    case roomBedroom = "room-bedroom"
    case roomKitchen = "room-kitchen"
    case chatMonsteraNewleaf = "chat-monstera-newleaf"
    case cameraViewfinderFiddle = "camera-viewfinder-fiddle"
    case emptyWindowsill = "empty-windowsill"

    public var id: String { rawValue }

    /// Asset name matching both `DesignSystem` bundle resources and `Assets.xcassets`.
    public var assetName: String { rawValue }

    /// Resolves the bundled JPEG file URL inside `Bundle.module`.
    public static func resourceURL(for photo: SaviaBundledPhoto) -> URL? {
        let candidates: [String?] = ["Photos", "Resources/Photos", nil]
        for subdirectory in candidates {
            if let url = Bundle.module.url(
                forResource: photo.rawValue,
                withExtension: "jpg",
                subdirectory: subdirectory
            ) {
                return url
            }
        }
        return nil
    }

    /// Loads compressed JPEG bytes for a bundled photograph from `Bundle.module`.
    public static func loadJPEGData(for photo: SaviaBundledPhoto) -> Data? {
        guard let url = resourceURL(for: photo) else { return nil }
        return try? Data(contentsOf: url)
    }

    /// Loads compressed JPEG bytes for this bundled photograph.
    public func loadJPEGData() -> Data? {
        Self.loadJPEGData(for: self)
    }

    #if canImport(UIKit)
    /// Loads a decoded `UIImage` for a bundled photograph from `Bundle.module`.
    public static func loadPlatformImage(for photo: SaviaBundledPhoto) -> UIImage? {
        guard let data = loadJPEGData(for: photo) else { return nil }
        return UIImage(data: data)
    }
    #elseif canImport(AppKit)
    /// Loads a decoded `NSImage` for a bundled photograph from `Bundle.module`.
    public static func loadPlatformImage(for photo: SaviaBundledPhoto) -> NSImage? {
        guard let data = loadJPEGData(for: photo) else { return nil }
        return NSImage(data: data)
    }
    #endif

    /// Matches a plant species or nickname (EN/PL/scientific) to its bundled photograph.
    /// Returns `nil` for unknown species so `SaviaPhoto` renders the calm neutral leaf placeholder.
    public static func forPlant(species: String?, nickname: String?) -> SaviaBundledPhoto? {
        let combined = [species, nickname]
            .compactMap { $0 }
            .joined(separator: " ")
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)

        if combined.isEmpty {
            return nil
        }
        if combined.contains("monstera") || combined.contains("deliciosa") {
            return .plantMonstera
        }
        if combined.contains("ficus")
            || combined.contains("fikus")
            || combined.contains("fiddle")
            || combined.contains("lyrata") {
            return .plantFiddle
        }
        if combined.contains("pothos")
            || combined.contains("epipremnum")
            || combined.contains("scindapsus")
            || combined.contains("zlocist") {
            return .plantPothos
        }
        if combined.contains("echeveria")
            || combined.contains("eszewe")
            || combined.contains("succulent")
            || combined.contains("sukulent")
            || combined.contains("perle") {
            return .plantEcheveria
        }
        if combined.contains("calathea")
            || combined.contains("kalatea")
            || combined.contains("orbifolia")
            || combined.contains("goeppertia") {
            return .plantCalathea
        }
        if combined.contains("snake")
            || combined.contains("sansevieria")
            || combined.contains("sansewieria")
            || combined.contains("trifasciata")
            || combined.contains("wezownica") {
            return .plantSnake
        }
        return nil
    }

    /// Convenience matcher taking a `PlantRecord`.
    public static func forPlant(_ plant: PlantRecord) -> SaviaBundledPhoto? {
        let species = [plant.speciesCommon, plant.speciesScientific]
            .compactMap { $0 }
            .joined(separator: " ")
        return forPlant(species: species.isEmpty ? nil : species, nickname: plant.nickname)
    }

    /// Matches a room name (EN/PL) to its bundled room photograph, or returns `nil` for custom rooms.
    public static func forRoom(name: String?) -> SaviaBundledPhoto? {
        guard let name else { return nil }
        let normalized = name
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)

        if normalized.contains("living") || normalized.contains("salon") || normalized.contains("lounge") {
            return .roomLiving
        }
        if normalized.contains("bed") || normalized.contains("sypial") {
            return .roomBedroom
        }
        if normalized.contains("kitchen") || normalized.contains("kuchn") {
            return .roomKitchen
        }
        return nil
    }
}

/// Editorial photograph view supporting local user JPEGs, file URLs, and bundled botanical photos.
/// Unknown or missing photos display a quiet `#F2EFE9` tile with an SF Symbol `leaf` — never drawn plants.
public struct SaviaPhoto: View {
    public enum Source: Equatable, Sendable {
        case bundled(SaviaBundledPhoto)
        case jpegData(Data)
        case fileURL(URL)
        case none
    }

    private let source: Source
    private let fallback: SaviaBundledPhoto?
    private let cornerRadius: CGFloat
    private let showsBorder: Bool
    private let tightCrop: Bool
    private let contentMode: ContentMode
    private let accessibilityLabelText: String?

    public init(
        source: Source,
        fallback: SaviaBundledPhoto? = nil,
        cornerRadius: CGFloat = 0,
        showsBorder: Bool = true,
        tightCrop: Bool = false,
        contentMode: ContentMode = .fill,
        accessibilityLabel: String? = nil
    ) {
        self.source = source
        self.fallback = fallback
        self.cornerRadius = cornerRadius
        self.showsBorder = showsBorder
        self.tightCrop = tightCrop
        self.contentMode = contentMode
        self.accessibilityLabelText = accessibilityLabel
    }

    public init(
        bundled: SaviaBundledPhoto?,
        cornerRadius: CGFloat = 0,
        showsBorder: Bool = true,
        tightCrop: Bool = false,
        contentMode: ContentMode = .fill,
        accessibilityLabel: String? = nil
    ) {
        self.source = bundled.map(Source.bundled) ?? .none
        self.fallback = nil
        self.cornerRadius = cornerRadius
        self.showsBorder = showsBorder
        self.tightCrop = tightCrop
        self.contentMode = contentMode
        self.accessibilityLabelText = accessibilityLabel
    }

    public init(
        imageData: Data?,
        fallback: SaviaBundledPhoto? = nil,
        cornerRadius: CGFloat = 0,
        showsBorder: Bool = true,
        tightCrop: Bool = false,
        contentMode: ContentMode = .fill,
        accessibilityLabel: String? = nil
    ) {
        if let imageData, !imageData.isEmpty {
            self.source = .jpegData(imageData)
        } else {
            self.source = fallback.map(Source.bundled) ?? .none
        }
        self.fallback = fallback
        self.cornerRadius = cornerRadius
        self.showsBorder = showsBorder
        self.tightCrop = tightCrop
        self.contentMode = contentMode
        self.accessibilityLabelText = accessibilityLabel
    }

    public init(
        fileURL: URL?,
        fallback: SaviaBundledPhoto? = nil,
        cornerRadius: CGFloat = 0,
        showsBorder: Bool = true,
        tightCrop: Bool = false,
        contentMode: ContentMode = .fill,
        accessibilityLabel: String? = nil
    ) {
        if let fileURL {
            self.source = .fileURL(fileURL)
        } else {
            self.source = fallback.map(Source.bundled) ?? .none
        }
        self.fallback = fallback
        self.cornerRadius = cornerRadius
        self.showsBorder = showsBorder
        self.tightCrop = tightCrop
        self.contentMode = contentMode
        self.accessibilityLabelText = accessibilityLabel
    }

    public init(
        plant: PlantRecord,
        imageData: Data? = nil,
        cornerRadius: CGFloat = 0,
        showsBorder: Bool = true,
        tightCrop: Bool = false,
        contentMode: ContentMode = .fill
    ) {
        let matched = SaviaBundledPhoto.forPlant(plant)
        self.init(
            imageData: imageData,
            fallback: matched,
            cornerRadius: cornerRadius,
            showsBorder: showsBorder,
            tightCrop: tightCrop,
            contentMode: contentMode,
            accessibilityLabel: plant.nickname
        )
    }

    public init(
        roomName: String,
        imageData: Data? = nil,
        cornerRadius: CGFloat = 0,
        showsBorder: Bool = true,
        tightCrop: Bool = false,
        contentMode: ContentMode = .fill
    ) {
        let matched = SaviaBundledPhoto.forRoom(name: roomName)
        self.init(
            imageData: imageData,
            fallback: matched,
            cornerRadius: cornerRadius,
            showsBorder: showsBorder,
            tightCrop: tightCrop,
            contentMode: contentMode,
            accessibilityLabel: roomName
        )
    }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)

        photoContent
            .clipShape(shape)
            .overlay {
                if showsBorder {
                    shape.strokeBorder(SaviaColors.photoHairline, lineWidth: 0.5)
                }
            }
            .accessibilityLabel(accessibilityLabelText ?? "")
    }

    @ViewBuilder
    private var photoContent: some View {
        if let swiftUIImage = resolvedImage() {
            Color.clear
                .overlay {
                    swiftUIImage
                        .resizable()
                        .aspectRatio(contentMode: contentMode)
                        .scaleEffect(tightCrop ? 1.65 : 1.0, anchor: UnitPoint(x: 0.5, y: 0.58))
                }
                .clipped()
        } else {
            GeometryReader { proxy in
                let minSide = min(proxy.size.width, proxy.size.height)
                ZStack {
                    SaviaColors.surfaceRecessed
                    Image(systemName: "leaf")
                        .font(.system(size: max(14, minSide * 0.32), weight: .regular))
                        .foregroundStyle(SaviaColors.inkTertiary)
                }
                .frame(width: proxy.size.width, height: proxy.size.height)
            }
        }
    }

    private func resolvedImage() -> Image? {
        if let primary = decodeImage(for: source) {
            return primary
        }
        if let fallback, let fallbackImage = decodeBundledImage(fallback) {
            return fallbackImage
        }
        return nil
    }

    private func decodeImage(for source: Source) -> Image? {
        switch source {
        case let .bundled(photo):
            return decodeBundledImage(photo)
        case let .jpegData(data):
            return decodeImage(from: data)
        case let .fileURL(url):
            guard let data = try? Data(contentsOf: url) else { return nil }
            return decodeImage(from: data)
        case .none:
            return nil
        }
    }

    private func decodeBundledImage(_ photo: SaviaBundledPhoto) -> Image? {
        #if canImport(UIKit)
        if let uiImage = SaviaBundledPhoto.loadPlatformImage(for: photo) {
            return Image(uiImage: uiImage)
        }
        #elseif canImport(AppKit)
        if let nsImage = SaviaBundledPhoto.loadPlatformImage(for: photo) {
            return Image(nsImage: nsImage)
        }
        #endif
        return nil
    }

    private func decodeImage(from data: Data) -> Image? {
        guard !data.isEmpty else { return nil }
        #if canImport(UIKit)
        if let uiImage = UIImage(data: data) {
            return Image(uiImage: uiImage)
        }
        #elseif canImport(AppKit)
        if let nsImage = NSImage(data: data) {
            return Image(nsImage: nsImage)
        }
        #endif
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            return nil
        }
        return Image(decorative: cgImage, scale: 1.0)
    }
}
