import CoreDomain
import Foundation

/// Pure botanical parsing & localization helpers used by `MockAPIClient` chat turns.
enum MockBotanicalParser {
    struct VolumeCorrection: Equatable, Sendable {
        let volumeMl: Int
        let namedPlantHint: String?
    }

    static func isPestOrContagionQuery(_ text: String) -> Bool {
        let triggers = [
            "spider mite", "spider mites", "webbing", "fungus gnat", "fungus gnats",
            "tiny black flies", "small dark flies", "gnats", "mealybug", "mealybugs",
            "ziemiórk", "ziemiork", "czarne muszki", "muszki", "przędziork", "przedziork",
            "wełnowc", "welnowc", "pajęczynk", "pajeczynk"
        ]
        return triggers.contains { text.contains($0) }
    }

    static func isCalatheaOrRadiatorQuery(_ text: String, plant: PlantRecord) -> Bool {
        let species = "\(plant.nickname) \(plant.speciesCommon ?? "") \(plant.speciesScientific ?? "")".lowercased()
        let isCalatheaPlant = species.contains("calathea") || species.contains("kalatea") || species.contains("goeppertia")
        let mentionsCalathea = text.contains("calathea") || text.contains("kalatea")
        let mentionsRadiator = text.contains("radiator") || text.contains("grzejnik") || text.contains("kaloryfer")
        return isCalatheaPlant || mentionsCalathea || mentionsRadiator
    }

    static func isSymptomQuery(_ text: String) -> Bool {
        let symptoms = [
            "brown", "yellow", "spot", "droop", "wilting", "sick", "mushy", "rot",
            "brązow", "brazow", "żółt", "zolt", "plam", "więdn", "wiedn", "chora", "gnije"
        ]
        return symptoms.contains { text.contains($0) }
    }

    static func isSucculent(_ plant: PlantRecord) -> Bool {
        let species = "\(plant.nickname) \(plant.speciesCommon ?? "") \(plant.speciesScientific ?? "")".lowercased()
        let matchesSpecies = species.contains("echeveria")
            || species.contains("esze")
            || species.contains("succulent")
            || species.contains("sukulent")
            || species.contains("cactus")
            || species.contains("haworthia")
            || species.contains("aloe")
        if matchesSpecies { return true }
        return (plant.careProfile?.baseCheckIntervalDays ?? 0) >= 14
    }

    static func isRoomWateringUpdate(_ text: String) -> Bool {
        let wholeRoom = text.contains("watered everything")
            || text.contains("watered all")
            || text.contains("podlałem wszystkie")
            || text.contains("podlałam wszystkie")
            || text.contains("podlałem wszystko")
            || text.contains("podlałam wszystko")
            || text.contains("cały salon")
        if wholeRoom { return true }

        let wateredVerb = text.contains("watered ") || text.contains("podlałam ") || text.contains("podlałem ")
        let hasMixedException = text.contains(" but ") || text.contains(" except ")
            || text.contains(" oprócz ") || text.contains(" ale ")
        return wateredVerb && hasMixedException
    }

    /// Parses Imperial (`fl oz`, `oz`) and Metric (`ml`) conversational corrections accurately.
    /// Example: `"Actually 8 fl oz for Monstera"` -> `237 ml`, `namedPlantHint: "monstera"`.
    static func extractVolumeCorrection(from text: String) -> VolumeCorrection? {
        let isCorrection = text.contains("actually")
            || text.contains("właściwie")
            || text.contains("wlasciwie")
            || text.contains("change to")
            || text.contains("zmień na")
            || text.contains("popraw na")
        guard isCorrection else { return nil }

        guard let regex = try? NSRegularExpression(
            pattern: #"(\d+(?:[.,]\d+)?)\s*(fl\s*oz|oz|ml)\b"#,
            options: [.caseInsensitive]
        ) else {
            return nil
        }
        let range = NSRange(text.startIndex ..< text.endIndex, in: text)
        guard let match = regex.firstMatch(in: text, range: range),
              let numberRange = Range(match.range(at: 1), in: text),
              let unitRange = Range(match.range(at: 2), in: text) else {
            return nil
        }

        let numberRaw = text[numberRange].replacingOccurrences(of: ",", with: ".")
        guard let numeric = Double(numberRaw) else { return nil }
        let unitToken = text[unitRange].lowercased()

        let mlValue: Int
        if unitToken.contains("oz") {
            mlValue = Int((numeric * 29.5735295625).rounded())
        } else {
            mlValue = Int(numeric.rounded())
        }
        guard (10 ... 3000).contains(mlValue) else { return nil }

        return VolumeCorrection(
            volumeMl: mlValue,
            namedPlantHint: extractNamedPlantHint(from: text)
        )
    }

    static func extractNamedPlantHint(from text: String) -> String? {
        let tokens = [
            "monstera", "ficus", "fikus", "fiddle", "pothos", "epipremnum",
            "echeveria", "esze", "succulent", "sukulent", "calathea", "kalatea"
        ]
        return tokens.first { text.contains($0) }
    }

    static func matchesPlant(_ plant: PlantRecord, inClause clause: String) -> Bool {
        let fields = [
            plant.nickname.lowercased(),
            plant.speciesCommon?.lowercased() ?? "",
            plant.speciesScientific?.lowercased() ?? ""
        ]
        if fields.contains(where: { !$0.isEmpty && clause.contains($0) }) {
            return true
        }
        let aliases: [(speciesKey: String, triggers: [String])] = [
            ("monstera", ["monstera", "monster"]),
            ("ficus", ["ficus", "fikus", "fiddle"]),
            ("epipremnum", ["pothos", "epipremnum"]),
            ("echeveria", ["echeveria", "esze", "succulent", "sukulent"]),
            ("goeppertia", ["calathea", "kalatea"])
        ]
        let combinedSpecies = fields.joined(separator: " ")
        for entry in aliases where combinedSpecies.contains(entry.speciesKey) {
            if entry.triggers.contains(where: { clause.contains($0) }) {
                return true
            }
        }
        return false
    }

    static func localizedPotPhrase(_ material: PotMaterial, language: AppLanguage) -> String {
        let isPL = language == .pl
        switch material {
        case .terracotta: return isPL ? "oddychającej glinianej doniczce" : "breathable terracotta pot"
        case .plastic: return isPL ? "plastikowej doniczce" : "plastic nursery pot"
        case .ceramicGlazed: return isPL ? "ceramicznej doniczce" : "glazed ceramic pot"
        case .selfWatering: return isPL ? "doniczce samonawadniającej" : "self-watering pot"
        case .cachepot: return isPL ? "osłonce" : "decorative cachepot"
        case .other: return isPL ? "doniczce" : "pot"
        }
    }

    static func localizedCanopyAdjective(_ canopy: CanopySize, language: AppLanguage) -> String {
        switch (canopy, language) {
        case (.compact, .en): return "compact"
        case (.compact, .pl): return "kompaktowa"
        case (.medium, .en): return "medium"
        case (.medium, .pl): return "średnia"
        case (.large, .en): return "floor"
        case (.large, .pl): return "duża"
        case (.trailing, .en): return "trailing"
        case (.trailing, .pl): return "zwisająca"
        }
    }

    static func polishInRoomPhrase(_ roomName: String) -> String {
        switch roomName.lowercased() {
        case "living room", "salon": return "w Salonie"
        case "bedroom", "sypialnia": return "w Sypialni"
        case "kitchen", "kuchnia": return "w Kuchni"
        default: return "(\(roomName))"
        }
    }
}
