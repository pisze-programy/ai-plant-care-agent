import CoreDomain
import CoreGraphics
import CryptoKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Low-memory on-device JPEG photo compression pipeline using `ImageIO`.
/// - Full JPEG: max 1600 px long edge, target 120–250 KB, hard ceiling <= 350 KB.
/// - Thumb JPEG: max 360 px long edge, target 20–35 KB, hard ceiling <= 50 KB.
/// - Bakes EXIF orientation into `.up` pixel coordinates.
/// - Converts all pixel data to standard `sRGB`.
/// - Strips `{GPS}`, `{ExifAux}`, `{MakerApple}`, serial numbers, and user comments.
public struct ImageCompressor: Sendable {
    public struct Budget: Equatable, Sendable {
        public let maxLongEdgePx: Int
        public let initialQuality: Double
        public let qualityStep: Double
        public let minQuality: Double
        public let targetMaxBytes: Int
        public let hardCapBytes: Int
        public let minFallbackEdgePx: Int

        public init(
            maxLongEdgePx: Int,
            initialQuality: Double,
            qualityStep: Double = 0.08,
            minQuality: Double = 0.50,
            targetMaxBytes: Int,
            hardCapBytes: Int,
            minFallbackEdgePx: Int
        ) {
            self.maxLongEdgePx = maxLongEdgePx
            self.initialQuality = initialQuality
            self.qualityStep = qualityStep
            self.minQuality = minQuality
            self.targetMaxBytes = targetMaxBytes
            self.hardCapBytes = hardCapBytes
            self.minFallbackEdgePx = minFallbackEdgePx
        }

        public static let full = Budget(
            maxLongEdgePx: AppGroupConstants.maxFullLongEdgePx,
            initialQuality: 0.78,
            qualityStep: 0.08,
            minQuality: 0.50,
            targetMaxBytes: 250_000,
            hardCapBytes: AppGroupConstants.maxFullJPEGBytes,
            minFallbackEdgePx: 640
        )

        public static let thumb = Budget(
            maxLongEdgePx: AppGroupConstants.maxThumbLongEdgePx,
            initialQuality: 0.68,
            qualityStep: 0.08,
            minQuality: 0.50,
            targetMaxBytes: 35_000,
            hardCapBytes: AppGroupConstants.maxThumbJPEGBytes,
            minFallbackEdgePx: 180
        )
    }

    public init() {}

    /// Compresses raw captured image bytes silently into sanitized `sRGB` upright JPEG derivatives.
    public func compress(
        imageData: Data,
        fullBudget: Budget = .full,
        thumbBudget: Budget = .thumb
    ) throws -> CompressedPhotoPair {
        let sourceOptions: [CFString: Any] = [
            kCGImageSourceShouldCache: false
        ]
        guard let imageSource = CGImageSourceCreateWithData(
            imageData as CFData,
            sourceOptions as CFDictionary
        ), CGImageSourceGetCount(imageSource) > 0 else {
            throw SaviaError.photoUnreadable
        }

        let fullResult = try encodeDerivative(from: imageSource, budget: fullBudget)
        let thumbResult = try encodeDerivative(from: imageSource, budget: thumbBudget)

        let digest = SHA256.hash(data: fullResult.data)
        let sha256Hex = digest.map { String(format: "%02x", $0) }.joined()

        return CompressedPhotoPair(
            fullData: fullResult.data,
            thumbData: thumbResult.data,
            sha256: sha256Hex,
            width: fullResult.width,
            height: fullResult.height,
            thumbWidth: thumbResult.width,
            thumbHeight: thumbResult.height,
            mimeType: "image/jpeg"
        )
    }

    private struct EncodedDerivative {
        let data: Data
        let width: Int
        let height: Int
    }

    private func encodeDerivative(
        from source: CGImageSource,
        budget: Budget
    ) throws -> EncodedDerivative {
        var currentEdge = budget.maxLongEdgePx

        while currentEdge >= budget.minFallbackEdgePx {
            let srgbImage = try makeUprightSRGBImage(from: source, maxLongEdge: currentEdge)
            var quality = budget.initialQuality
            var smallestData: Data?

            while true {
                let encoded = try encodeCleanJPEG(image: srgbImage, quality: quality)
                if smallestData == nil || encoded.count < (smallestData?.count ?? Int.max) {
                    smallestData = encoded
                }
                if encoded.count <= budget.targetMaxBytes {
                    return EncodedDerivative(data: encoded, width: srgbImage.width, height: srgbImage.height)
                }
                if quality <= budget.minQuality + 0.001 {
                    break
                }
                quality = max(budget.minQuality, quality - budget.qualityStep)
            }

            if let candidate = smallestData, candidate.count <= budget.hardCapBytes {
                return EncodedDerivative(data: candidate, width: srgbImage.width, height: srgbImage.height)
            }

            let nextEdge = Int(Double(currentEdge) * 0.85)
            if nextEdge >= currentEdge {
                break
            }
            currentEdge = nextEdge
        }

        throw SaviaError.photoTooLarge
    }

    private func makeUprightSRGBImage(
        from source: CGImageSource,
        maxLongEdge: Int
    ) throws -> CGImage {
        let thumbnailOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxLongEdge
        ]

        guard let downsampled = CGImageSourceCreateThumbnailAtIndex(
            source,
            0,
            thumbnailOptions as CFDictionary
        ) else {
            throw SaviaError.photoUnreadable
        }

        guard let srgbColorSpace = CGColorSpace(name: CGColorSpace.sRGB) else {
            throw SaviaError.photoUnreadable
        }

        let width = downsampled.width
        let height = downsampled.height
        guard width > 0, height > 0 else {
            throw SaviaError.photoUnreadable
        }

        let bitmapInfo = CGImageAlphaInfo.noneSkipLast.rawValue
            | CGBitmapInfo.byteOrder32Big.rawValue
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: srgbColorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            throw SaviaError.photoUnreadable
        }

        context.interpolationQuality = .high
        context.draw(downsampled, in: CGRect(x: 0, y: 0, width: width, height: height))

        guard let normalized = context.makeImage() else {
            throw SaviaError.photoUnreadable
        }
        return normalized
    }

    private func encodeCleanJPEG(image: CGImage, quality: Double) throws -> Data {
        let outputData = NSMutableData()
        let jpegType = UTType.jpeg.identifier as CFString

        guard let destination = CGImageDestinationCreateWithData(
            outputData,
            jpegType,
            1,
            nil
        ) else {
            throw SaviaError.photoUnreadable
        }

        // Fresh sRGB CGImage carries zero source metadata; enforce upright orientation (1 = .up)
        // and exclude GPS/XMP explicitly so output is strictly clean standard JPEG (`public.jpeg`).
        let properties: [CFString: Any] = [
            kCGImageDestinationLossyCompressionQuality: quality,
            kCGImagePropertyOrientation: 1,
            kCGImageMetadataShouldExcludeGPS: true,
            kCGImageMetadataShouldExcludeXMP: true
        ]

        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            throw SaviaError.photoUnreadable
        }

        return outputData as Data
    }
}
