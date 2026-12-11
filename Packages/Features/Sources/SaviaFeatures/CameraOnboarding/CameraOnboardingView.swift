import ComposableArchitecture
import CoreDomain
import DesignSystem
import PhotosUI
import SwiftUI

public struct CameraOnboardingView: View {
    @Bindable var store: StoreOf<CameraOnboardingFeature>
    @State private var selectedPhotoItem: PhotosPickerItem?
    @State private var isShowingCameraPicker: Bool = false

    public init(store: StoreOf<CameraOnboardingFeature>) {
        self.store = store
    }

    public var body: some View {
        let strings = SaviaStrings(store.language)
        ZStack(alignment: .bottom) {
            photoBackdrop(strings: strings)

            VStack {
                topChrome(strings: strings)
                Spacer()
            }

            bottomSheet(strings: strings)
        }
        .background(SaviaColors.canvasCeramic.ignoresSafeArea())
        .task {
            store.send(.onAppear)
        }
        .onChange(of: selectedPhotoItem) { _, newItem in
            guard let newItem else { return }
            Task {
                if let data = try? await newItem.loadTransferable(type: Data.self) {
                    store.send(.photoDataCaptured(data))
                }
            }
        }
        #if os(iOS)
        .fullScreenCover(isPresented: $isShowingCameraPicker) {
            CameraCapturePicker(
                onCapture: { data in
                    isShowingCameraPicker = false
                    store.send(.photoDataCaptured(data))
                },
                onCancel: {
                    isShowingCameraPicker = false
                }
            )
            .ignoresSafeArea()
        }
        #endif
    }

    private func photoBackdrop(strings: SaviaStrings) -> some View {
        ZStack {
            if let data = store.capturedImageData {
                BotanicalPortraitView(subject: previewSubject, imageData: data)
                    .ignoresSafeArea()
            } else {
                BotanicalPortraitView(subject: previewSubject)
                    .ignoresSafeArea()
            }

            framingBrackets
                .padding(.horizontal, 36)
                .padding(.top, 96)
                .padding(.bottom, 340)
        }
    }

    private var previewSubject: BotanicalPortraitView.Subject {
        switch store.selectedSamplePreset {
        case .fiddleLeafFig, .blurryTestShot: return .ficus
        case .floorMonstera: return .monstera
        case .pearlEcheveria: return .succulent
        case .calathea: return .genericPlant
        }
    }

    private var framingBrackets: some View {
        GeometryReader { geo in
            let len: CGFloat = 24
            Path { path in
                let width = geo.size.width
                let height = geo.size.height
                path.move(to: CGPoint(x: 0, y: len))
                path.addLine(to: CGPoint(x: 0, y: 0))
                path.addLine(to: CGPoint(x: len, y: 0))

                path.move(to: CGPoint(x: width - len, y: 0))
                path.addLine(to: CGPoint(x: width, y: 0))
                path.addLine(to: CGPoint(x: width, y: len))

                path.move(to: CGPoint(x: 0, y: height - len))
                path.addLine(to: CGPoint(x: 0, y: height))
                path.addLine(to: CGPoint(x: len, y: height))

                path.move(to: CGPoint(x: width - len, y: height))
                path.addLine(to: CGPoint(x: width, y: height))
                path.addLine(to: CGPoint(x: width, y: height - len))
            }
            .stroke(Color.white.opacity(0.85), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
        }
        .allowsHitTesting(false)
    }

    private func topChrome(strings: SaviaStrings) -> some View {
        HStack {
            Button {
                store.send(.closeTapped)
            } label: {
                SaviaGlassCapsule(horizontalPadding: 11, verticalPadding: 11) {
                    Image(systemName: "xmark")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(SaviaColors.inkPrimary)
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(strings.cameraClose)

            Spacer()

            if store.savedBatchCount > 0 {
                SaviaGlassCapsule(horizontalPadding: 12, verticalPadding: 7) {
                    Text(strings.savedBatchProgress(store.savedBatchCount))
                        .font(SaviaTypography.uiCaption)
                        .foregroundStyle(SaviaColors.sagePrimary)
                        .saviaTabularNumerals()
                }
            }

            if store.stage != .capture {
                Button {
                    store.send(.retakeTapped)
                } label: {
                    SaviaGlassCapsule(horizontalPadding: 14, verticalPadding: 8) {
                        HStack(spacing: 6) {
                            Image(systemName: "camera.rotate")
                                .font(.system(size: 13, weight: .semibold))
                            Text(strings.cameraRetake)
                                .font(SaviaTypography.uiCaption)
                                .fontWeight(.semibold)
                        }
                        .foregroundStyle(SaviaColors.inkPrimary)
                    }
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, SaviaSpacing.lg)
        .padding(.top, SaviaSpacing.md)
    }

    private func bottomSheet(strings: SaviaStrings) -> some View {
        SaviaGlassCard(cornerRadius: SaviaRadius.xl, padding: SaviaSpacing.xl) {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: SaviaSpacing.md) {
                    switch store.stage {
                    case .capture:
                        captureContent(strings: strings)
                    case .identifying:
                        identifyingContent(strings: strings)
                    case .review:
                        reviewContent(strings: strings)
                    case let .blurryRetake(guidance):
                        blurryRetakeContent(guidance: guidance, strings: strings)
                    case let .error(message):
                        errorContent(message: message, strings: strings)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(maxHeight: 460)
        }
        .padding(.horizontal, SaviaSpacing.sm)
        .padding(.bottom, SaviaSpacing.sm)
    }

    private func captureContent(strings: SaviaStrings) -> some View {
        VStack(alignment: .leading, spacing: SaviaSpacing.md) {
            Text(strings.cameraCaptureTitle)
                .font(SaviaTypography.displaySpeciesTitle)
                .foregroundStyle(SaviaColors.inkPrimary)
            Text(strings.cameraCaptureHint)
                .font(SaviaTypography.uiBody)
                .foregroundStyle(SaviaColors.inkSecondary)

            if CameraCapturePicker.isCameraAvailable {
                SaviaPrimaryButton(strings.cameraTakeShot, systemImage: "camera.fill", tone: .sage) {
                    isShowingCameraPicker = true
                }
            } else {
                #if targetEnvironment(simulator) || DEBUG
                SaviaPrimaryButton(strings.cameraTakeShot, systemImage: "camera.fill", tone: .sage) {
                    store.send(.samplePresetTapped(store.selectedSamplePreset))
                }
                #endif
            }

            PhotosPicker(selection: $selectedPhotoItem, matching: .images) {
                HStack(spacing: SaviaSpacing.sm) {
                    Image(systemName: "photo.on.rectangle")
                        .font(SaviaTypography.uiButton)
                    Text(strings.cameraChooseFromLibrary)
                        .font(SaviaTypography.uiButton)
                }
                .foregroundStyle(SaviaColors.inkPrimary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 13)
                .background(SaviaColors.surfaceRecessed, in: Capsule())
                .overlay(Capsule().strokeBorder(SaviaColors.borderDivider, lineWidth: 1))
            }
            .buttonStyle(.plain)

            #if targetEnvironment(simulator) || DEBUG
            VStack(alignment: .leading, spacing: SaviaSpacing.xs) {
                Text(strings.cameraSampleShelfLabel)
                    .font(SaviaTypography.uiCaption)
                    .foregroundStyle(SaviaColors.inkSecondary)
                SaviaFlowLayout(horizontalSpacing: 8, verticalSpacing: 8) {
                    ForEach(SamplePlantPhotoPreset.allCases) { preset in
                        SaviaRoomChip(
                            title: preset.title(in: store.language),
                            isSelected: store.selectedSamplePreset == preset
                        ) {
                            store.send(.samplePresetTapped(preset))
                        }
                    }
                }
            }
            #endif
        }
    }

    private func identifyingContent(strings: SaviaStrings) -> some View {
        HStack(spacing: SaviaSpacing.md) {
            ProgressView()
                .tint(SaviaColors.sagePrimary)
            Text(strings.cameraIdentifyingLabel)
                .font(SaviaTypography.uiButton)
                .foregroundStyle(SaviaColors.inkPrimary)
        }
        .padding(.vertical, SaviaSpacing.lg)
    }

    @ViewBuilder
    private func reviewContent(strings: SaviaStrings) -> some View {
        if let candidate = store.selectedCandidate {
            VStack(alignment: .leading, spacing: SaviaSpacing.md) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(candidate.commonName)
                        .font(SaviaTypography.displaySpeciesTitle)
                        .foregroundStyle(SaviaColors.inkPrimary)
                    Text(candidate.scientificName)
                        .font(SaviaTypography.uiBody)
                        .italic()
                        .foregroundStyle(SaviaColors.inkSecondary)
                }

                if store.isShowingAlternatives {
                    alternativesPickerSection(strings: strings)
                }

                VStack(alignment: .leading, spacing: SaviaSpacing.xs) {
                    Text(strings.cameraWhereDoesItLive)
                        .font(SaviaTypography.uiCaption)
                        .foregroundStyle(SaviaColors.inkSecondary)

                    SaviaFlowLayout(horizontalSpacing: 8, verticalSpacing: 8) {
                        ForEach(store.availableRooms, id: \.self) { room in
                            SaviaRoomChip(
                                title: room,
                                isSelected: store.selectedRoomName == room
                            ) {
                                store.send(.roomChipTapped(room))
                            }
                        }
                        SaviaRoomChip(title: strings.cameraAddNewRoomChip, isSelected: store.isAddingNewRoom) {
                            store.send(.toggleNewRoomInput)
                        }
                    }

                    if store.isAddingNewRoom {
                        HStack(spacing: SaviaSpacing.sm) {
                            TextField(strings.cameraNewRoomPlaceholder, text: $store.newRoomDraft)
                                .font(SaviaTypography.uiBody)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 9)
                                .background(SaviaColors.surfaceCard, in: Capsule())
                                .overlay(Capsule().strokeBorder(SaviaColors.borderDivider, lineWidth: 1))

                            SaviaPrimaryButton(strings.cameraAddRoomConfirm, tone: .sage, isFullWidth: false) {
                                store.send(.confirmNewRoomTapped)
                            }
                        }
                        .padding(.top, 4)
                    }
                }

                HStack(alignment: .top, spacing: SaviaSpacing.sm) {
                    Image(systemName: "drop")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(SaviaColors.waterPrimary)
                        .padding(.top, 2)
                    Text(
                        strings.carePlanSummary(
                            intervalDays: candidate.careProfile.baseCheckIntervalDays,
                            volumeMl: candidate.careProfile.waterVolumeMl,
                            unit: store.unit
                        )
                    )
                    .font(SaviaTypography.uiCaption)
                    .foregroundStyle(SaviaColors.inkPrimary)
                    .saviaTabularNumerals()
                }
                .padding(SaviaSpacing.md)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    SaviaColors.surfaceWarmTint,
                    in: RoundedRectangle(cornerRadius: SaviaRadius.md, style: .continuous)
                )

                VStack(spacing: SaviaSpacing.sm) {
                    SaviaPrimaryButton(strings.saveToRoom(store.selectedRoomName), tone: .water) {
                        store.send(.saveSingleTapped)
                    }
                    .disabled(store.isSaving)

                    SaviaSecondaryButton(strings.cameraSaveAndAddAnother) {
                        store.send(.saveAndAddAnotherTapped)
                    }
                    .disabled(store.isSaving)

                    Button {
                        store.send(.notThisPlantTapped)
                    } label: {
                        Text(strings.cameraNotThisPlant)
                            .font(SaviaTypography.uiCaption)
                            .foregroundStyle(SaviaColors.inkSecondary)
                            .padding(.top, 2)
                    }
                    .buttonStyle(.plain)
                    .frame(maxWidth: .infinity, alignment: .center)
                }
            }
        }
    }

    private func alternativesPickerSection(strings: SaviaStrings) -> some View {
        VStack(alignment: .leading, spacing: SaviaSpacing.sm) {
            Text(strings.cameraOtherMatchesTitle)
                .font(SaviaTypography.uiCaption)
                .foregroundStyle(SaviaColors.inkSecondary)
            SaviaFlowLayout(horizontalSpacing: 8, verticalSpacing: 8) {
                ForEach(Array(store.candidates.enumerated()), id: \.element.id) { idx, option in
                    SaviaRoomChip(
                        title: option.commonName,
                        isSelected: idx == store.selectedCandidateIndex
                    ) {
                        store.send(.selectCandidateIndex(idx))
                    }
                }
            }

            HStack(spacing: SaviaSpacing.sm) {
                TextField(strings.cameraCustomPlantPlaceholder, text: $store.customPlantDraft)
                    .font(SaviaTypography.uiBody)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(SaviaColors.surfaceCard, in: Capsule())
                    .overlay(Capsule().strokeBorder(SaviaColors.borderDivider, lineWidth: 1))

                SaviaPrimaryButton(strings.cameraUseCustomName, tone: .sage, isFullWidth: false) {
                    store.send(.applyCustomPlantNameTapped)
                }
            }

            SaviaSecondaryButton(
                strings.cameraAskSaviaToIdentify,
                systemImage: "bubble.left.and.bubble.right"
            ) {
                store.send(.askSaviaToIdentifyTapped)
            }
        }
    }

    private func blurryRetakeContent(guidance: String, strings: SaviaStrings) -> some View {
        VStack(alignment: .leading, spacing: SaviaSpacing.md) {
            Text(strings.cameraBlurryTitle)
                .font(SaviaTypography.displaySheetTitle)
                .foregroundStyle(SaviaColors.inkPrimary)
            Text(guidance)
                .font(SaviaTypography.uiBody)
                .foregroundStyle(SaviaColors.inkSecondary)
            SaviaPrimaryButton(strings.cameraRetake, systemImage: "camera.fill", tone: .sage) {
                store.send(.retakeTapped)
            }
        }
    }

    private func errorContent(message: String, strings: SaviaStrings) -> some View {
        VStack(alignment: .leading, spacing: SaviaSpacing.md) {
            Text(message)
                .font(SaviaTypography.uiBody)
                .foregroundStyle(SaviaColors.inkPrimary)
            SaviaPrimaryButton(strings.cameraRetake, systemImage: "camera.fill", tone: .sage) {
                store.send(.retakeTapped)
            }
        }
    }
}
