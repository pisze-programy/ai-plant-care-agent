import Foundation
import SwiftUI

#if canImport(UIKit)
import UIKit

/// Lightweight native camera capture sheet backed by `UIImagePickerController(sourceType: .camera)`.
/// Used on physical iPhones; Simulator falls back cleanly to PhotosPicker or debug sample presets.
public struct CameraCapturePicker: UIViewControllerRepresentable {
    public let onCapture: (Data) -> Void
    public let onCancel: () -> Void

    public static var isCameraAvailable: Bool {
        UIImagePickerController.isSourceTypeAvailable(.camera)
    }

    public init(
        onCapture: @escaping (Data) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.onCapture = onCapture
        self.onCancel = onCancel
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator(onCapture: onCapture, onCancel: onCancel)
    }

    public func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.cameraCaptureMode = .photo
        picker.delegate = context.coordinator
        return picker
    }

    public func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}

    public final class Coordinator: NSObject, UINavigationControllerDelegate, UIImagePickerControllerDelegate {
        private let onCapture: (Data) -> Void
        private let onCancel: () -> Void

        init(
            onCapture: @escaping (Data) -> Void,
            onCancel: @escaping () -> Void
        ) {
            self.onCapture = onCapture
            self.onCancel = onCancel
        }

        public func imagePickerController(
            _ picker: UIImagePickerController,
            didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]
        ) {
            if let image = info[.originalImage] as? UIImage,
               let jpegData = image.jpegData(compressionQuality: 0.9) {
                onCapture(jpegData)
            } else {
                onCancel()
            }
        }

        public func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            onCancel()
        }
    }
}
#else
public struct CameraCapturePicker: View {
    public static var isCameraAvailable: Bool { false }

    public init(
        onCapture: @escaping (Data) -> Void,
        onCancel: @escaping () -> Void
    ) {}

    public var body: some View {
        EmptyView()
    }
}
#endif
