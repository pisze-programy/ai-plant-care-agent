import CoreDomain
import DesignSystem
import Foundation

/// Sample botanical presets used when testing camera onboarding & chat photos in DEBUG/Simulator builds.
/// Loads real bundled editorial photographs through `SaviaBundledPhoto` so local testing exercises the
/// real `ImageCompressor` JPEG pipeline (zero Canvas or vector drawing).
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

    /// Corresponding bundled editorial photograph asset.
    public var bundledPhoto: SaviaBundledPhoto {
        switch self {
        case .fiddleLeafFig, .blurryTestShot: return .plantFiddle
        case .floorMonstera: return .plantMonstera
        case .pearlEcheveria: return .plantEcheveria
        case .calathea: return .plantCalathea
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

    /// Maps an existing plant to a species-matched sample preset.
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

    /// Loads real bundled JPEG bytes from `DesignSystem` so Simulator exercises the real `ImageCompressor` pipeline.
    public func makeSampleJPEGData() -> Data {
        if self == .blurryTestShot {
            return Data("BLURRY_PHOTO_SAMPLE".utf8)
        }
        return SaviaBundledPhoto.loadJPEGData(for: bundledPhoto) ?? Data()
    }
}
