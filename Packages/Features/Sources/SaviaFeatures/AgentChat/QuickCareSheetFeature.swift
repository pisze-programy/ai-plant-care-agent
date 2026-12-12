import ComposableArchitecture
import CoreDomain
import DesignSystem
import PhotosUI
import Sharing
import SwiftUI

@Reducer
public struct QuickCareSheetFeature: Sendable {
    @ObservableState
    public struct State: Equatable, Sendable {
        @Shared(.appStorage(AppGroupConstants.appLanguageKey)) public var language: AppLanguage = .en
        @Shared(.appStorage(AppGroupConstants.measurementUnitKey)) public var unit: MeasurementUnit = .metric
        public var suggestedWaterMl: Int?
        public var activePlant: PlantRecord?

        public init(suggestedWaterMl: Int? = 250, activePlant: PlantRecord? = nil) {
            self.suggestedWaterMl = suggestedWaterMl
            self.activePlant = activePlant
        }
    }

    public enum Action: Equatable, Sendable {
        case takePhotoTapped
        case photoLibraryPicked(Data)
        case sampleHealthyPhotoTapped
        case sampleBlurryPhotoTapped
        case logWateringTapped
        case soilDryTapped
        case soilStillDampTapped
        case otherCareTapped
        case closeTapped
        case delegate(Delegate)

        @CasePathable
        public enum Delegate: Equatable, Sendable {
            case sendPhoto(Data, caption: String?)
            case logWatering(amountMl: Int)
            case logSoilCheck(isDry: Bool)
            case prefillOtherCare
            case dismiss
        }
    }

    public init() {}

    public var body: some ReducerOf<Self> {
        Reduce { state, action in
            switch action {
            case .takePhotoTapped:
                let preset = SamplePlantPhotoPreset.matching(plant: state.activePlant)
                let sampleData = preset.makeSampleJPEGData()
                return .send(.delegate(.sendPhoto(sampleData, caption: nil)))

            case let .photoLibraryPicked(data):
                return .send(.delegate(.sendPhoto(data, caption: nil)))

            case .sampleHealthyPhotoTapped:
                let preset = SamplePlantPhotoPreset.matching(plant: state.activePlant)
                let sampleData = preset.makeSampleJPEGData()
                let caption = state.language == .pl
                    ? "Gotowe! Właśnie rozwija się nowy liść."
                    : "Done! A new leaf is unfurling."
                return .send(.delegate(.sendPhoto(sampleData, caption: caption)))

            case .sampleBlurryPhotoTapped:
                let blurry = SamplePlantPhotoPreset.blurryTestShot.makeSampleJPEGData()
                return .send(.delegate(.sendPhoto(blurry, caption: nil)))

            case .logWateringTapped:
                guard let amountMl = state.suggestedWaterMl else { return .none }
                return .send(.delegate(.logWatering(amountMl: amountMl)))

            case .soilDryTapped:
                return .send(.delegate(.logSoilCheck(isDry: true)))

            case .soilStillDampTapped:
                return .send(.delegate(.logSoilCheck(isDry: false)))

            case .otherCareTapped:
                return .send(.delegate(.prefillOtherCare))

            case .closeTapped:
                return .send(.delegate(.dismiss))

            case .delegate:
                return .none
            }
        }
    }
}

public struct QuickCareSheetView: View {
    let store: StoreOf<QuickCareSheetFeature>
    @State private var selectedPhotoItem: PhotosPickerItem?
    @State private var isShowingCameraPicker: Bool = false

    public init(store: StoreOf<QuickCareSheetFeature>) {
        self.store = store
    }

    public var body: some View {
        let strings = SaviaStrings(store.language)

        NavigationStack {
            List {
                Section {
                    quickRow(
                        icon: "camera.fill",
                        squircleColor: SaviaColors.sagePrimary,
                        title: strings.quickCareTakePhoto
                    ) {
                        if CameraCapturePicker.isCameraAvailable {
                            isShowingCameraPicker = true
                        } else {
                            store.send(.takePhotoTapped)
                        }
                    }

                    PhotosPicker(selection: $selectedPhotoItem, matching: .images) {
                        QuickCareRowLabel(
                            icon: "photo.on.rectangle",
                            squircleColor: SaviaColors.sagePrimary,
                            title: strings.quickCarePhotoLibrary
                        )
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(SaviaColors.surfaceCard)
                }

                Section {
                    if let waterMl = store.suggestedWaterMl {
                        let formattedWater = store.unit.formatVolume(ml: waterMl, language: store.language)
                        quickRow(
                            icon: "drop.fill",
                            squircleColor: SaviaColors.waterPrimary,
                            title: "\(strings.quickCareLogWatering) · \(formattedWater)"
                        ) {
                            store.send(.logWateringTapped)
                        }
                    }

                    quickRow(
                        icon: "sun.max.fill",
                        squircleColor: SaviaColors.ochrePrimary,
                        title: strings.quickCareSoilDry
                    ) {
                        store.send(.soilDryTapped)
                    }

                    quickRow(
                        icon: "humidity.fill",
                        squircleColor: SaviaColors.waterPrimary,
                        title: strings.quickCareSoilDamp
                    ) {
                        store.send(.soilStillDampTapped)
                    }

                    quickRow(
                        icon: "scissors",
                        squircleColor: SaviaColors.inkSecondary,
                        title: strings.quickCareOtherCare
                    ) {
                        store.send(.otherCareTapped)
                    }
                }

                #if DEBUG
                Section {
                    Button(strings.quickCareSampleHealthy) {
                        store.send(.sampleHealthyPhotoTapped)
                    }
                    .foregroundStyle(SaviaColors.sagePrimary)
                    .listRowBackground(SaviaColors.surfaceCard)

                    Button(strings.quickCareSampleBlurry) {
                        store.send(.sampleBlurryPhotoTapped)
                    }
                    .foregroundStyle(SaviaColors.inkSecondary)
                    .listRowBackground(SaviaColors.surfaceCard)
                }
                #endif
            }
            #if os(iOS)
            .listStyle(.insetGrouped)
            #endif
            .scrollContentBackground(.hidden)
            .background(SaviaColors.canvasCeramic.ignoresSafeArea())
            .navigationTitle(strings.quickCareTitle)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(role: .close) {
                        store.send(.closeTapped)
                    }
                }
            }
        }
        .onChange(of: selectedPhotoItem) { _, newValue in
            guard let item = newValue else { return }
            selectedPhotoItem = nil
            Task {
                if let data = try? await item.loadTransferable(type: Data.self) {
                    store.send(.photoLibraryPicked(data))
                }
            }
        }
        #if os(iOS)
        .fullScreenCover(isPresented: $isShowingCameraPicker) {
            CameraCapturePicker(
                onCapture: { data in
                    isShowingCameraPicker = false
                    store.send(.photoLibraryPicked(data))
                },
                onCancel: {
                    isShowingCameraPicker = false
                }
            )
            .ignoresSafeArea()
        }
        #endif
    }

    private func quickRow(
        icon: String,
        squircleColor: Color,
        title: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            QuickCareRowLabel(icon: icon, squircleColor: squircleColor, title: title)
        }
        .buttonStyle(.plain)
        .listRowBackground(SaviaColors.surfaceCard)
    }
}

private struct QuickCareRowLabel: View {
    let icon: String
    let squircleColor: Color
    let title: String

    var body: some View {
        HStack(spacing: SaviaSpacing.md) {
            ZStack {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(squircleColor)
                    .frame(width: 29, height: 29)
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color.white)
            }
            Text(title)
                .font(SaviaTypography.chatBody)
                .foregroundStyle(SaviaColors.inkPrimary)
                .saviaTabularNumerals()
            Spacer()
            Image(systemName: "chevron.right")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(SaviaColors.inkTertiary)
        }
        .contentShape(Rectangle())
    }
}
