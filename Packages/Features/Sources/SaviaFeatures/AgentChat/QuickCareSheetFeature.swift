import ComposableArchitecture
import CoreDomain
import DesignSystem
import PhotosUI
import Sharing
import SwiftUI

@Reducer
public struct QuickCareSheetFeature: Sendable {
    @ObservableState
    public struct State: Equatable {
        @Shared(.appStorage(AppGroupConstants.appLanguageKey)) public var language: AppLanguage = .en
        @Shared(.appStorage(AppGroupConstants.measurementUnitKey)) public var unit: MeasurementUnit = .metric
        public var suggestedWaterMl: Int?
        public var activePlant: PlantRecord?

        public init(suggestedWaterMl: Int? = 500, activePlant: PlantRecord? = nil) {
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

        ScrollView {
            VStack(alignment: .leading, spacing: SaviaSpacing.lg) {
                HStack {
                    Text(strings.quickCareTitle)
                        .font(SaviaTypography.displaySheetTitle)
                        .foregroundStyle(SaviaColors.inkPrimary)
                    Spacer()
                    Button {
                        store.send(.closeTapped)
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(SaviaColors.inkSecondary)
                            .frame(width: 32, height: 32)
                            .background(SaviaColors.surfaceRecessed, in: Circle())
                    }
                    .buttonStyle(.plain)
                }

                VStack(spacing: SaviaSpacing.sm) {
                    quickRow(
                        icon: "camera.fill",
                        tint: SaviaColors.sagePrimary,
                        badgeFill: SaviaColors.sageTint,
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
                            tint: SaviaColors.sagePrimary,
                            badgeFill: SaviaColors.sageTint,
                            title: strings.quickCarePhotoLibrary
                        )
                    }
                    .buttonStyle(.plain)

                    if let waterMl = store.suggestedWaterMl {
                        let formattedWater = store.unit.formatVolume(ml: waterMl, language: store.language)
                        quickRow(
                            icon: "drop.fill",
                            tint: SaviaColors.waterPrimary,
                            badgeFill: SaviaColors.waterTint,
                            title: "\(strings.quickCareLogWatering) · \(formattedWater)"
                        ) {
                            store.send(.logWateringTapped)
                        }
                    }

                    quickRow(
                        icon: "sun.max.fill",
                        tint: SaviaColors.ochrePrimary,
                        badgeFill: SaviaColors.ochreTint,
                        title: strings.quickCareSoilDry
                    ) {
                        store.send(.soilDryTapped)
                    }

                    quickRow(
                        icon: "humidity.fill",
                        tint: SaviaColors.waterPrimary,
                        badgeFill: SaviaColors.waterTint,
                        title: strings.quickCareSoilDamp
                    ) {
                        store.send(.soilStillDampTapped)
                    }

                    quickRow(
                        icon: "scissors",
                        tint: SaviaColors.inkSecondary,
                        badgeFill: SaviaColors.surfaceRecessed,
                        title: strings.quickCareOtherCare
                    ) {
                        store.send(.otherCareTapped)
                    }
                }

                #if targetEnvironment(simulator)
                VStack(alignment: .leading, spacing: SaviaSpacing.xs) {
                    Divider().overlay(SaviaColors.borderDivider)
                    HStack(spacing: SaviaSpacing.sm) {
                        SaviaSecondaryButton(strings.quickCareSampleHealthy, systemImage: "leaf.fill") {
                            store.send(.sampleHealthyPhotoTapped)
                        }
                        SaviaSecondaryButton(strings.quickCareSampleBlurry, systemImage: "camera.metering.unknown") {
                            store.send(.sampleBlurryPhotoTapped)
                        }
                    }
                }
                #endif
            }
            .padding(SaviaSpacing.xl)
        }
        .background(SaviaColors.canvasCeramic.ignoresSafeArea())
        .onChange(of: selectedPhotoItem) { _, newValue in
            guard let item = newValue else { return }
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
        tint: Color,
        badgeFill: Color,
        title: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            QuickCareRowLabel(icon: icon, tint: tint, badgeFill: badgeFill, title: title)
        }
        .buttonStyle(.plain)
    }
}

private struct QuickCareRowLabel: View {
    let icon: String
    let tint: Color
    let badgeFill: Color
    let title: String

    var body: some View {
        HStack(spacing: SaviaSpacing.md) {
            ZStack {
                RoundedRectangle(cornerRadius: SaviaRadius.sm, style: .continuous)
                    .fill(badgeFill)
                    .frame(width: 38, height: 38)
                Image(systemName: icon)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(tint)
            }
            Text(title)
                .font(SaviaTypography.uiButton)
                .foregroundStyle(SaviaColors.inkPrimary)
                .saviaTabularNumerals()
            Spacer()
            Image(systemName: "chevron.right")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(SaviaColors.inkTertiary)
        }
        .padding(.horizontal, SaviaSpacing.md)
        .padding(.vertical, 10)
        .background(SaviaColors.surfaceCard, in: RoundedRectangle(cornerRadius: SaviaRadius.md, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: SaviaRadius.md, style: .continuous)
                .strokeBorder(SaviaColors.borderDivider, lineWidth: 1)
        )
    }
}
