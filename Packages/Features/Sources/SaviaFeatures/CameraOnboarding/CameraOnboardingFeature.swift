import ComposableArchitecture
import CoreDomain
import CorePersistence
import CoreSync
import Dependencies
import Foundation
import OSLog
import SaviaMedia
import Sharing

@Reducer
public struct CameraOnboardingFeature: Sendable {
    private static let logger = Logger(subsystem: "com.piszeprogramy.savia", category: "CameraOnboarding")
    public enum Stage: Equatable, Sendable {
        case capture
        case identifying
        case review
        case blurryRetake(String)
        case error(String)
    }

    @ObservableState
    public struct State: Equatable {
        @Shared(.appStorage(AppGroupConstants.appLanguageKey)) public var language: AppLanguage = .en
        @Shared(.appStorage(AppGroupConstants.measurementUnitKey)) public var unit: MeasurementUnit = .metric

        public var stage: Stage = .capture
        public var capturedImageData: Data?
        public var compressedPair: CompressedPhotoPair?
        public var ingestedPhoto: PhotoRecord?
        public var candidates: [OnboardingCandidate] = []
        public var selectedCandidateIndex: Int = 0
        public var isShowingAlternatives: Bool = false
        public var availableRooms: [String] = ["Living Room", "Bedroom", "Kitchen"]
        public var existingRoomRecords: [RoomRecord] = []
        public var selectedRoomName: String = "Living Room"
        public var isAddingNewRoom: Bool = false
        public var newRoomDraft: String = ""
        public var customPlantDraft: String = ""
        public var isSaving: Bool = false
        public var savedBatchCount: Int = 0
        public var selectedSamplePreset: SamplePlantPhotoPreset = .fiddleLeafFig
        public var pendingSampleHint: String?

        public init(
            stage: Stage = .capture,
            availableRooms: [String] = ["Living Room", "Bedroom", "Kitchen"],
            selectedRoomName: String = "Living Room"
        ) {
            self.stage = stage
            self.availableRooms = availableRooms
            self.selectedRoomName = selectedRoomName
        }

        public var selectedCandidate: OnboardingCandidate? {
            guard candidates.indices.contains(selectedCandidateIndex) else { return candidates.first }
            return candidates[selectedCandidateIndex]
        }
    }

    public enum Action: BindableAction, Equatable, Sendable {
        case binding(BindingAction<State>)
        case onAppear
        case roomsLoaded([RoomRecord])
        case samplePresetTapped(SamplePlantPhotoPreset)
        case photoDataCaptured(Data)
        case photoIdentified(
            compressed: CompressedPhotoPair?,
            result: Result<PhotoIngestResponse, SaviaError>
        )
        case retakeTapped
        case roomChipTapped(String)
        case toggleNewRoomInput
        case confirmNewRoomTapped
        case notThisPlantTapped
        case selectCandidateIndex(Int)
        case applyCustomPlantNameTapped
        case askSaviaToIdentifyTapped
        case saveSingleTapped
        case saveAndAddAnotherTapped
        case plantSaved(batchContinue: Bool, errorMessage: String?)
        case closeTapped
        case delegate(Delegate)

        @CasePathable
        public enum Delegate: Equatable, Sendable {
            case finished(savedCount: Int)
            case plantSavedRefreshNeeded
            case askSaviaInChat(photoData: Data?, prompt: String)
        }
    }

    @Dependency(\.mediaClient) var mediaClient
    @Dependency(\.apiClient) var apiClient
    @Dependency(\.databaseClient) var databaseClient
    @Dependency(\.date.now) var now
    @Dependency(\.uuid) var uuid

    public init() {}

    public var body: some ReducerOf<Self> {
        BindingReducer()
        Reduce { state, action in
            switch action {
            case .binding:
                return .none

            case .onAppear:
                return .run { send in
                    let rooms = (try? await databaseClient.fetchActiveRooms()) ?? []
                    await send(.roomsLoaded(rooms))
                }

            case let .roomsLoaded(records):
                state.existingRoomRecords = records
                let strings = SaviaStrings(state.language)
                var names = records.map { strings.localizedRoomName($0.name) }
                let defaults = [
                    strings.localizedRoomName("Living Room"),
                    strings.localizedRoomName("Bedroom"),
                    strings.localizedRoomName("Kitchen")
                ]
                for def in defaults where !names.contains(def) {
                    names.append(def)
                }
                state.availableRooms = names
                if !names.contains(state.selectedRoomName), let first = names.first {
                    state.selectedRoomName = first
                }
                return .none

            case let .samplePresetTapped(preset):
                state.selectedSamplePreset = preset
                state.pendingSampleHint = preset.sampleHint
                let data = preset.makeSampleJPEGData()
                return .send(.photoDataCaptured(data))

            case let .photoDataCaptured(rawData):
                state.capturedImageData = rawData
                state.stage = .identifying
                state.isShowingAlternatives = false
                let language = state.language
                let unit = state.unit
                let sampleHint = state.pendingSampleHint
                state.pendingSampleHint = nil
                let idempotencyKey = uuid().uuidString

                return .run { send in
                    let isBlurryMarker = rawData.count < 120
                        || String(data: rawData, encoding: .utf8)?.contains("BLURRY_PHOTO") == true
                    do {
                        let compressed: CompressedPhotoPair?
                        let request: PhotoIngestRequest
                        if isBlurryMarker {
                            compressed = nil
                            request = PhotoIngestRequest(
                                kind: .onboarding,
                                fullJPEGData: rawData,
                                thumbJPEGData: rawData,
                                sha256: "blurry-\(idempotencyKey)",
                                width: 100,
                                height: 100,
                                triggerOnboarding: true,
                                language: language,
                                measurementUnit: unit,
                                idempotencyKey: idempotencyKey,
                                sampleHint: sampleHint ?? "blurry"
                            )
                        } else {
                            let pair = try await mediaClient.compress(rawData)
                            compressed = pair
                            request = PhotoIngestRequest(
                                kind: .onboarding,
                                fullJPEGData: pair.fullData,
                                thumbJPEGData: pair.thumbData,
                                sha256: pair.sha256,
                                width: pair.width,
                                height: pair.height,
                                triggerOnboarding: true,
                                language: language,
                                measurementUnit: unit,
                                idempotencyKey: idempotencyKey,
                                sampleHint: sampleHint
                            )
                        }
                        let response = try await apiClient.ingestPhoto(request)
                        await send(.photoIdentified(compressed: compressed, result: .success(response)))
                    } catch let error as SaviaError {
                        await send(.photoIdentified(compressed: nil, result: .failure(error)))
                    } catch {
                        await send(.photoIdentified(compressed: nil, result: .failure(.photoUnreadable)))
                    }
                }

            case let .photoIdentified(compressed, result):
                state.compressedPair = compressed
                switch result {
                case let .success(response):
                    state.ingestedPhoto = response.photo
                    if response.photoQuality != .clear {
                        let guidance = response.retakeGuidance
                            ?? SaviaStrings(state.language).cameraBlurryFallbackBody
                        state.stage = .blurryRetake(guidance)
                        return .none
                    }

                    var allCandidates = response.candidates
                    if allCandidates.isEmpty {
                        allCandidates = MockBotanicalSeed.onboardingCandidates(
                            language: state.language,
                            unit: state.unit,
                            sequenceIndex: state.savedBatchCount
                        )
                    }
                    state.candidates = allCandidates
                    state.selectedCandidateIndex = 0
                    state.isShowingAlternatives = response.isLowConfidence
                    if let suggested = allCandidates.first?.suggestedRoomName {
                        let localized = SaviaStrings(state.language).localizedRoomName(suggested)
                        if !state.availableRooms.contains(localized) {
                            state.availableRooms.insert(localized, at: 0)
                        }
                        state.selectedRoomName = localized
                    }
                    state.stage = .review
                    return .none

                case let .failure(error):
                    state.stage = .error(error.consumerMessage(in: state.language))
                    return .none
                }

            case .retakeTapped:
                state.stage = .capture
                state.capturedImageData = nil
                state.compressedPair = nil
                state.ingestedPhoto = nil
                state.candidates = []
                state.isShowingAlternatives = false
                return .none

            case let .roomChipTapped(roomName):
                state.selectedRoomName = roomName
                state.isAddingNewRoom = false
                return .none

            case .toggleNewRoomInput:
                state.isAddingNewRoom.toggle()
                if !state.isAddingNewRoom {
                    state.newRoomDraft = ""
                }
                return .none

            case .confirmNewRoomTapped:
                let cleaned = state.newRoomDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !cleaned.isEmpty else { return .none }
                if !state.availableRooms.contains(cleaned) {
                    state.availableRooms.append(cleaned)
                }
                state.selectedRoomName = cleaned
                state.newRoomDraft = ""
                state.isAddingNewRoom = false
                return .none

            case .notThisPlantTapped:
                if state.candidates.count < 3 {
                    let alternatives = [0, 1, 2].flatMap { idx in
                        MockBotanicalSeed.onboardingCandidates(
                            language: state.language,
                            unit: state.unit,
                            sequenceIndex: idx
                        )
                    }
                    var merged = state.candidates
                    for candidate in alternatives where !merged.contains(where: { $0.scientificName == candidate.scientificName }) {
                        merged.append(candidate)
                    }
                    state.candidates = merged
                }
                state.isShowingAlternatives = true
                return .none

            case let .selectCandidateIndex(index):
                guard state.candidates.indices.contains(index) else { return .none }
                state.selectedCandidateIndex = index
                state.isShowingAlternatives = false
                return .none

            case .applyCustomPlantNameTapped:
                let cleaned = state.customPlantDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !cleaned.isEmpty else { return .none }
                let profile = BotanicalCareProfile(
                    canopySize: .medium,
                    potMaterial: .ceramicGlazed,
                    hasDrainageHole: true,
                    lightExposure: .brightIndirect,
                    waterVolumeMl: 250,
                    baseCheckIntervalDays: 7
                )
                let summary = SaviaStrings(state.language).carePlanSummary(
                    intervalDays: profile.baseCheckIntervalDays,
                    volumeMl: profile.waterVolumeMl,
                    unit: state.unit
                )
                let customCandidate = OnboardingCandidate(
                    id: "custom-\(uuid().uuidString.lowercased())",
                    commonName: cleaned,
                    scientificName: cleaned,
                    confidence: 1.0,
                    suggestedRoomName: state.selectedRoomName,
                    careSummary: summary,
                    careProfile: profile
                )
                state.candidates.insert(customCandidate, at: 0)
                state.selectedCandidateIndex = 0
                state.customPlantDraft = ""
                state.isShowingAlternatives = false
                return .none

            case .askSaviaToIdentifyTapped:
                let draft = state.customPlantDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                let prompt: String
                if !draft.isEmpty {
                    prompt = state.language == .pl
                        ? "Pomóż mi rozpoznać tę roślinę — wygląda jak \(draft)."
                        : "Can you help identify this plant? I think it might be \(draft)."
                } else {
                    prompt = state.language == .pl
                        ? "Nie jestem pewna, co to za roślina. Pomożesz ją rozpoznać?"
                        : "I am not sure which plant this is. Can you help identify it?"
                }
                return .send(.delegate(.askSaviaInChat(photoData: state.capturedImageData, prompt: prompt)))

            case .saveSingleTapped:
                return persistSelectedPlant(state: &state, batchContinue: false)

            case .saveAndAddAnotherTapped:
                return persistSelectedPlant(state: &state, batchContinue: true)

            case let .plantSaved(batchContinue, errorMessage):
                state.isSaving = false
                if let errorMessage {
                    state.stage = .error(errorMessage)
                    return .none
                }
                state.savedBatchCount += 1
                if batchContinue {
                    state.stage = .capture
                    state.capturedImageData = nil
                    state.compressedPair = nil
                    state.ingestedPhoto = nil
                    state.candidates = []
                    state.isShowingAlternatives = false
                    return .send(.delegate(.plantSavedRefreshNeeded))
                }
                let totalSaved = state.savedBatchCount
                return .concatenate(
                    .send(.delegate(.plantSavedRefreshNeeded)),
                    .send(.delegate(.finished(savedCount: totalSaved)))
                )

            case .closeTapped:
                return .send(.delegate(.finished(savedCount: state.savedBatchCount)))

            case .delegate:
                return .none
            }
        }
    }

    private func persistSelectedPlant(state: inout State, batchContinue: Bool) -> Effect<Action> {
        guard !state.isSaving, let candidate = state.selectedCandidate else { return .none }
        state.isSaving = true

        let nowMs = Int64(now.timeIntervalSince1970 * 1000)
        let selectedRoomName = state.selectedRoomName
        let existingRooms = state.existingRoomRecords
        let language = state.language
        let unit = state.unit
        let compressedPair = state.compressedPair
        let ingestedPhoto = state.ingestedPhoto
        let plantId: String
        if let serverPlantId = ingestedPhoto?.plantId, !serverPlantId.isEmpty {
            plantId = serverPlantId
        } else {
            plantId = "plant-\(uuid().uuidString.lowercased())"
        }
        let newRoomId = "room-\(uuid().uuidString.lowercased())"
        let jobId = "job-\(uuid().uuidString.lowercased())"
        let strings = SaviaStrings(language)
        let errorFallback = strings.persistenceSaveError

        return .run { send in
            do {
                let user: UserRecord
                if let existingUser = try await databaseClient.fetchPrimaryUser() {
                    user = existingUser
                } else {
                    user = MockBotanicalSeed.makeDefaultUser(nowMs: nowMs, language: language, unit: unit)
                    try await databaseClient.upsertUser(user)
                }

                let resolvedRoom: RoomRecord
                if let matched = existingRooms.first(where: {
                    strings.localizedRoomName($0.name).caseInsensitiveCompare(selectedRoomName) == .orderedSame
                        || $0.name.caseInsensitiveCompare(selectedRoomName) == .orderedSame
                }) {
                    resolvedRoom = matched
                } else {
                    let created = RoomRecord(
                        id: newRoomId,
                        userId: user.id,
                        name: selectedRoomName,
                        lightNotes: candidate.careProfile.lightExposure.consumerCaption(in: language),
                        createdAt: nowMs,
                        updatedAt: nowMs
                    )
                    try await databaseClient.upsertRoom(created)
                    resolvedRoom = created
                }

                let nextCheckAt = nowMs + Int64(candidate.careProfile.baseCheckIntervalDays) * 86_400_000
                let initialHealth: PlantHealthStatus =
                    (candidate.careProfile.activeRecoveryPlan != nil || candidate.careProfile.waterVolumeMl == nil)
                    ? .watch
                    : .healthy
                let plant = PlantRecord(
                    id: plantId,
                    userId: user.id,
                    roomId: resolvedRoom.id,
                    nickname: candidate.commonName,
                    speciesCommon: candidate.commonName,
                    speciesScientific: candidate.scientificName,
                    careProfile: candidate.careProfile,
                    healthStatus: initialHealth,
                    primaryPhotoId: ingestedPhoto?.id,
                    lastWateredAt: nil,
                    nextCheckAt: nextCheckAt,
                    createdAt: nowMs,
                    updatedAt: nowMs
                )
                try await databaseClient.upsertPlant(plant)

                if var photo = ingestedPhoto {
                    photo.plantId = plantId
                    photo.roomId = resolvedRoom.id
                    photo.userId = user.id
                    try await databaseClient.upsertPhoto(photo)
                    if let pair = compressedPair {
                        try await mediaClient.savePhotoPair(pair, photo.id)
                    }
                }

                let firstGoal = language == .pl
                    ? "Sprawdź ziemię: \(candidate.commonName)"
                    : "Soil check for \(candidate.commonName)"
                let firstJob = ProactiveJobRecord(
                    id: jobId,
                    userId: user.id,
                    roomId: resolvedRoom.id,
                    plantId: plantId,
                    jobType: .waterCheck,
                    dueAt: nextCheckAt,
                    promptGoal: firstGoal,
                    status: .pending,
                    createdAt: nowMs,
                    updatedAt: nowMs
                )
                try await databaseClient.upsertProactiveJob(firstJob)

                await send(.plantSaved(batchContinue: batchContinue, errorMessage: nil))
            } catch {
                Self.logger.error("Failed persisting onboarded plant: \(error.localizedDescription)")
                await send(.plantSaved(batchContinue: batchContinue, errorMessage: errorFallback))
            }
        }
    }
}
