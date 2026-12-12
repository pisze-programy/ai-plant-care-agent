import ComposableArchitecture
import CoreDomain
import DesignSystem
import PhotosUI
import SwiftUI

public struct CameraOnboardingView: View {
    @Bindable var store: StoreOf<CameraOnboardingFeature>
    @State private var selectedPhotoItem: PhotosPickerItem?
    @State private var isShowingCameraPicker: Bool = false
    @State private var isShowingDebugPresets: Bool = false
    @State private var sheetDetent: PresentationDetent = .fraction(0.48)

    public init(store: StoreOf<CameraOnboardingFeature>) {
        self.store = store
    }

    public var body: some View {
        let strings = SaviaStrings(store.language)
        let isSheetPresented = Binding<Bool>(
            get: {
                switch store.stage {
                case .review, .blurryRetake, .error:
                    return true
                case .capture, .identifying:
                    return false
                }
            },
            set: { presented in
                if !presented {
                    store.send(.retakeTapped)
                }
            }
        )

        ZStack {
            viewfinderBackdrop

            VStack {
                topChrome(strings: strings)
                Spacer()
                bottomCaptureChrome(strings: strings)
            }
        }
        .background(Color.black.ignoresSafeArea())
        .task {
            store.send(.onAppear)
        }
        .onChange(of: selectedPhotoItem) { _, newItem in
            guard let newItem else { return }
            selectedPhotoItem = nil
            Task {
                if let data = try? await newItem.loadTransferable(type: Data.self) {
                    store.send(.photoDataCaptured(data))
                }
            }
        }
        .sheet(isPresented: isSheetPresented) {
            stageSheetContent(strings: strings)
                .presentationDetents([.fraction(0.48), .large], selection: $sheetDetent)
                .presentationBackgroundInteraction(.enabled(upThrough: .fraction(0.48)))
                .presentationBackground(SaviaColors.canvasCeramic.opacity(0.96))
                .presentationDragIndicator(.visible)
        }
        #if DEBUG
        .confirmationDialog(
            strings.cameraSampleShelfLabel,
            isPresented: $isShowingDebugPresets,
            titleVisibility: .visible
        ) {
            ForEach(SamplePlantPhotoPreset.allCases) { preset in
                Button(preset.title(in: store.language)) {
                    store.send(.samplePresetTapped(preset))
                }
            }
            Button(strings.cancelButton, role: .cancel) {}
        }
        #endif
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

    private var viewfinderBackdrop: some View {
        let isReviewFraming = store.stage != .capture
        return GeometryReader { geo in
            ZStack(alignment: .top) {
                SaviaColors.canvasCeramic
                    .ignoresSafeArea()

                if isReviewFraming {
                    let visibleHeight = geo.size.height * 0.58
                    SaviaPhoto(
                        imageData: store.capturedImageData,
                        fallback: .cameraViewfinderFiddle,
                        cornerRadius: 0,
                        showsBorder: false
                    )
                    .frame(width: geo.size.width, height: geo.size.height)
                    .offset(y: -geo.size.height * 0.36)
                    .frame(width: geo.size.width, height: visibleHeight, alignment: .top)
                    .clipped()
                } else {
                    SaviaPhoto(
                        imageData: store.capturedImageData,
                        fallback: .cameraViewfinderFiddle,
                        cornerRadius: 0,
                        showsBorder: false
                    )
                    .frame(width: geo.size.width, height: geo.size.height)
                }
            }
            .animation(.spring(response: 0.4, dampingFraction: 0.88), value: isReviewFraming)
        }
        .ignoresSafeArea()
    }

    private func topChrome(strings: SaviaStrings) -> some View {
        HStack {
            Button {
                store.send(.closeTapped)
            } label: {
                SaviaGlassCircle(diameter: SaviaSpacing.minTouchTarget, isInteractive: true) {
                    Image(systemName: "xmark")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(SaviaColors.inkPrimary)
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(strings.cameraClose)

            Spacer()

            if store.savedBatchCount > 0 {
                SaviaGlassCapsule(horizontalPadding: 14, verticalPadding: 10, isInteractive: false) {
                    Text(strings.savedBatchProgress(store.savedBatchCount))
                        .font(.system(.subheadline, weight: .semibold))
                        .foregroundStyle(SaviaColors.inkPrimary)
                        .saviaTabularNumerals()
                }
            }
        }
        .padding(.horizontal, SaviaSpacing.screenMargin)
        .padding(.top, SaviaSpacing.md)
    }

    @ViewBuilder
    private func bottomCaptureChrome(strings: SaviaStrings) -> some View {
        switch store.stage {
        case .capture:
            VStack(spacing: SaviaSpacing.xl) {
                SaviaGlassCapsule(horizontalPadding: 14, verticalPadding: 7, isInteractive: false) {
                    Text(strings.cameraCaptureHint)
                        .font(.system(.subheadline, weight: .medium))
                        .foregroundStyle(SaviaColors.inkPrimary)
                }

                HStack {
                    PhotosPicker(selection: $selectedPhotoItem, matching: .images) {
                        SaviaGlassCircle(diameter: SaviaSpacing.minTouchTarget, isInteractive: true) {
                            Image(systemName: "photo.on.rectangle")
                                .font(.system(size: 17, weight: .medium))
                                .foregroundStyle(SaviaColors.inkPrimary)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(strings.cameraChooseFromLibrary)

                    Spacer()

                    shutterButton(strings: strings)

                    Spacer()

                    Color.clear
                        .frame(width: SaviaSpacing.minTouchTarget, height: SaviaSpacing.minTouchTarget)
                }
            }
            .padding(.horizontal, SaviaSpacing.screenMargin)
            .padding(.bottom, SaviaSpacing.xl)

        case .identifying:
            SaviaGlassCapsule(horizontalPadding: 18, verticalPadding: 12, isInteractive: false) {
                HStack(spacing: SaviaSpacing.md) {
                    ProgressView()
                        .tint(SaviaColors.sagePrimary)
                    Text(strings.cameraIdentifyingLabel)
                        .font(SaviaTypography.uiButton)
                        .foregroundStyle(SaviaColors.inkPrimary)
                }
            }
            .padding(.bottom, SaviaSpacing.xxl)

        case .review, .blurryRetake, .error:
            EmptyView()
        }
    }

    private func shutterButton(strings: SaviaStrings) -> some View {
        ZStack {
            Circle()
                .stroke(Color.white, lineWidth: 4)
                .frame(width: 76, height: 76)
            Circle()
                .fill(Color.white)
                .frame(width: 62, height: 62)
        }
        .contentShape(Circle())
        .onTapGesture {
            if CameraCapturePicker.isCameraAvailable {
                isShowingCameraPicker = true
            } else {
                store.send(.samplePresetTapped(store.selectedSamplePreset))
            }
        }
        #if DEBUG
        .onLongPressGesture {
            isShowingDebugPresets = true
        }
        #endif
        .accessibilityLabel(strings.cameraTakeShot)
        .accessibilityAddTraits(.isButton)
    }

    @ViewBuilder
    private func stageSheetContent(strings: SaviaStrings) -> some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: SaviaSpacing.lg) {
                switch store.stage {
                case .review:
                    reviewContent(strings: strings)
                case let .blurryRetake(guidance):
                    blurryRetakeContent(guidance: guidance, strings: strings)
                case let .error(message):
                    errorContent(message: message, strings: strings)
                case .capture, .identifying:
                    EmptyView()
                }
            }
            .padding(SaviaSpacing.xxl)
        }
    }

    @ViewBuilder
    private func reviewContent(strings: SaviaStrings) -> some View {
        if let candidate = store.selectedCandidate {
            let confidenceLabel = candidate.confidence >= 0.85
                ? strings.cameraVeryLikely
                : strings.cameraGoodMatch

            VStack(alignment: .leading, spacing: SaviaSpacing.lg) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(candidate.commonName)
                        .font(SaviaTypography.speciesHeadline)
                        .foregroundStyle(SaviaColors.inkPrimary)

                    HStack(spacing: 6) {
                        Text(candidate.scientificName)
                            .font(SaviaTypography.secondary)
                            .italic()
                            .foregroundStyle(SaviaColors.inkSecondary)
                        Text("·")
                            .font(SaviaTypography.secondary)
                            .foregroundStyle(SaviaColors.inkTertiary)
                        Text(confidenceLabel)
                            .font(SaviaTypography.captionTabular)
                            .fontWeight(.medium)
                            .foregroundStyle(SaviaColors.sageText)
                    }
                }

                if store.isShowingAlternatives {
                    alternativesPickerSection(strings: strings)
                }

                roomSelectionSection(strings: strings)

                HStack(alignment: .firstTextBaseline, spacing: SaviaSpacing.sm) {
                    Image(systemName: "drop")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(SaviaColors.waterPrimary)
                    Text(
                        strings.carePlanSummary(
                            intervalDays: candidate.careProfile.baseCheckIntervalDays,
                            volumeMl: candidate.careProfile.waterVolumeMl,
                            unit: store.unit
                        )
                    )
                    .font(SaviaTypography.secondary)
                    .foregroundStyle(SaviaColors.inkSecondary)
                    .saviaTabularNumerals()
                }

                VStack(spacing: SaviaSpacing.sm) {
                    SaviaPrimaryButton(strings.saveToRoom(store.selectedRoomName), tone: .sage) {
                        store.send(.saveSingleTapped)
                    }
                    .disabled(store.isSaving)

                    SaviaSecondaryButton(strings.cameraSaveAndAddAnother) {
                        store.send(.saveAndAddAnotherTapped)
                    }
                    .disabled(store.isSaving)

                    Button {
                        sheetDetent = .large
                        store.send(.notThisPlantTapped)
                    } label: {
                        Text(strings.cameraNotThisPlant)
                            .font(SaviaTypography.secondary)
                            .foregroundStyle(SaviaColors.inkSecondary)
                            .padding(.top, SaviaSpacing.xs)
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
                .font(SaviaTypography.captionTabular)
                .foregroundStyle(SaviaColors.inkSecondary)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: SaviaSpacing.sm) {
                    ForEach(Array(store.candidates.enumerated()), id: \.element.id) { idx, option in
                        SaviaRoomChip(
                            title: option.commonName,
                            isSelected: idx == store.selectedCandidateIndex
                        ) {
                            store.send(.selectCandidateIndex(idx))
                        }
                    }
                }
            }

            HStack(spacing: SaviaSpacing.sm) {
                TextField(
                    "",
                    text: $store.customPlantDraft,
                    prompt: Text(strings.cameraCustomPlantPlaceholder).foregroundStyle(SaviaColors.inkSecondary)
                )
                    .font(SaviaTypography.chatBody)
                    .foregroundStyle(SaviaColors.inkPrimary)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(SaviaColors.surfaceCard, in: Capsule())
                    .overlay(Capsule().strokeBorder(SaviaColors.borderDivider, lineWidth: 0.5))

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
                .font(SaviaTypography.editorialHeadline)
                .foregroundStyle(SaviaColors.inkPrimary)
            Text(guidance)
                .font(SaviaTypography.chatBody)
                .foregroundStyle(SaviaColors.inkSecondary)
            SaviaPrimaryButton(strings.cameraRetake, systemImage: "camera.fill", tone: .sage) {
                store.send(.retakeTapped)
            }
        }
    }

    private func errorContent(message: String, strings: SaviaStrings) -> some View {
        VStack(alignment: .leading, spacing: SaviaSpacing.md) {
            Text(message)
                .font(SaviaTypography.chatBody)
                .foregroundStyle(SaviaColors.inkPrimary)
            SaviaPrimaryButton(strings.cameraRetake, systemImage: "camera.fill", tone: .sage) {
                store.send(.retakeTapped)
            }
        }
    }
}

extension CameraOnboardingView {
    func roomSelectionSection(strings: SaviaStrings) -> some View {
        VStack(alignment: .leading, spacing: SaviaSpacing.sm) {
            Text(strings.cameraWhereDoesItLive)
                .font(SaviaTypography.uiButton)
                .foregroundStyle(SaviaColors.inkPrimary)

            if store.availableRooms.count <= 5 {
                SaviaFlowLayout(horizontalSpacing: SaviaSpacing.sm, verticalSpacing: SaviaSpacing.sm) {
                    roomChipItems(strings: strings)
                }
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: SaviaSpacing.sm) {
                        roomChipItems(strings: strings)
                    }
                    .padding(.horizontal, SaviaSpacing.xxl)
                }
                .padding(.horizontal, -SaviaSpacing.xxl)
            }

            if store.isAddingNewRoom {
                HStack(spacing: SaviaSpacing.sm) {
                    TextField(
                        "",
                        text: $store.newRoomDraft,
                        prompt: Text(strings.cameraNewRoomPlaceholder).foregroundStyle(SaviaColors.inkSecondary)
                    )
                        .font(SaviaTypography.chatBody)
                        .foregroundStyle(SaviaColors.inkPrimary)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(SaviaColors.surfaceCard, in: Capsule())
                        .overlay(Capsule().strokeBorder(SaviaColors.borderDivider, lineWidth: 0.5))

                    SaviaPrimaryButton(strings.cameraAddRoomConfirm, tone: .sage, isFullWidth: false) {
                        store.send(.confirmNewRoomTapped)
                    }
                }
                .padding(.top, 4)
            }
        }
    }

    @ViewBuilder
    private func roomChipItems(strings: SaviaStrings) -> some View {
        ForEach(store.availableRooms, id: \.self) { room in
            SaviaRoomChip(
                title: room,
                isSelected: store.selectedRoomName == room
            ) {
                store.send(.roomChipTapped(room))
            }
        }
        SaviaRoomChip(
            title: strings.cameraAddNewRoomChip,
            isSelected: store.isAddingNewRoom,
            showsCheckmarkWhenSelected: false
        ) {
            store.send(.toggleNewRoomInput)
        }
    }
}
