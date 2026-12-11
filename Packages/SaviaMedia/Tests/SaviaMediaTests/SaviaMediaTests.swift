import CoreDomain
import CoreGraphics
import SaviaMedia
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers

@Suite("SaviaMedia Tests")
struct SaviaMediaTests {
    @Test("ImageCompressor enforces byte ceilings, sRGB, .up orientation, and strips all privacy metadata")
    func silentCompressionAndMetadataStripping() throws {
        // Create a large Display P3 landscape CGImage (3200 x 2400) encoded with EXIF orientation 6 (.right)
        // plus injected GPS, ExifAux, MakerApple, camera serial, and UserComment tags.
        let rawInputData = try makeSyntheticPhotoWithPrivacyMetadata(width: 3200, height: 2400)

        // Confirm input actually carries GPS & ExifAux tags before compression.
        let inputSource = try #require(CGImageSourceCreateWithData(rawInputData as CFData, nil))
        let inputProps = try #require(CGImageSourceCopyPropertiesAtIndex(inputSource, 0, nil) as? [CFString: Any])
        #expect(inputProps[kCGImagePropertyGPSDictionary] != nil)
        #expect(inputProps[kCGImagePropertyExifAuxDictionary] != nil)

        let compressor = ImageCompressor()
        let pair = try compressor.compress(imageData: rawInputData)

        // 1. Valid JPEG magic bytes and MIME type.
        #expect(pair.mimeType == "image/jpeg")
        #expect(pair.fullData.prefix(2) == Data([0xFF, 0xD8]))
        #expect(pair.thumbData.prefix(2) == Data([0xFF, 0xD8]))
        #expect(pair.sha256.count == 64)

        // 2. Strict byte budgets and dimensions.
        #expect(pair.fullData.count <= AppGroupConstants.maxFullJPEGBytes)
        #expect(pair.thumbData.count <= AppGroupConstants.maxThumbJPEGBytes)
        #expect(max(pair.width, pair.height) <= AppGroupConstants.maxFullLongEdgePx)
        #expect(max(pair.thumbWidth, pair.thumbHeight) <= AppGroupConstants.maxThumbLongEdgePx)

        // 3. Orientation (.right = 6) baked into pixel coordinates -> landscape 3200x2400 becomes portrait (height > width)!
        #expect(pair.height > pair.width)
        #expect(pair.thumbHeight > pair.thumbWidth)

        // 4. Inspect compressed full & thumb outputs via ImageIO: sRGB, .up orientation, ZERO GPS/ExifAux/MakerApple!
        for jpegData in [pair.fullData, pair.thumbData] {
            let source = try #require(CGImageSourceCreateWithData(jpegData as CFData, nil))
            let typeId = CGImageSourceGetType(source) as String?
            #expect(typeId == UTType.jpeg.identifier)

            let properties = try #require(
                CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
            )
            let orientation = properties[kCGImagePropertyOrientation] as? Int
            #expect(orientation == nil || orientation == 1)
            #expect(properties[kCGImagePropertyGPSDictionary] == nil)
            #expect(properties[kCGImagePropertyExifAuxDictionary] == nil)
            #expect(properties[kCGImagePropertyMakerAppleDictionary] == nil)
            if let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any] {
                #expect(exif[kCGImagePropertyExifUserComment] == nil)
                #expect(exif[kCGImagePropertyExifBodySerialNumber] == nil)
            }

            let decodedImage = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
            let colorSpaceName = decodedImage.colorSpace?.name as String?
            #expect(colorSpaceName == (CGColorSpace.sRGB as String))
        }
    }

    @Test("ImageCompressor rejects unreadable corrupted bytes cleanly")
    func rejectsUnreadableInput() {
        let compressor = ImageCompressor()
        #expect(throws: SaviaError.photoUnreadable) {
            _ = try compressor.compress(imageData: Data("not-an-image".utf8))
        }
    }

    @Test("ThumbnailCache enforces bounded disk budget and erases all local media cleanly")
    func thumbnailCacheBoundingAndErase() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("savia-media-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let cache = ThumbnailCache(
            diskCacheDirectory: tempDir.appendingPathComponent("thumbs", isDirectory: true),
            persistentMediaDirectory: tempDir.appendingPathComponent("photos", isDirectory: true),
            limits: ThumbnailCache.Limits(
                memoryCountLimit: 5,
                memoryTotalCostBytes: 50_000,
                diskBudgetBytes: 25_000
            )
        )

        let payload = Data(repeating: 0xAB, count: 10_000)
        for index in 0 ..< 5 {
            try await cache.storeThumbnail(payload, forKey: "photo-\(index)")
        }

        let diskBytes = await cache.currentDiskCacheBytes()
        #expect(diskBytes <= 25_000)

        let pair = CompressedPhotoPair(
            fullData: Data(repeating: 0xCD, count: 4_000),
            thumbData: Data(repeating: 0xEF, count: 1_000),
            sha256: String(repeating: "a", count: 64),
            width: 800,
            height: 600,
            thumbWidth: 360,
            thumbHeight: 270
        )
        try await cache.savePhotoPair(pair, photoId: "plant-hero")
        #expect(await cache.loadFullPhoto(photoId: "plant-hero") == pair.fullData)
        #expect(await cache.thumbnail(forKey: "plant-hero") == pair.thumbData)

        await cache.eraseAllMedia()
        #expect(await cache.loadFullPhoto(photoId: "plant-hero") == nil)
        #expect(await cache.thumbnail(forKey: "plant-hero") == nil)
    }

    private func makeSyntheticPhotoWithPrivacyMetadata(width: Int, height: Int) throws -> Data {
        let p3Space = try #require(CGColorSpace(name: CGColorSpace.displayP3))
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        let context = try #require(
            CGContext(
                data: nil,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: p3Space,
                bitmapInfo: bitmapInfo
            )
        )

        // Paint a warm ceramic background with botanical green leaf shapes.
        context.setFillColor(red: 0.96, green: 0.95, blue: 0.93, alpha: 1.0)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))

        for index in 0 ..< 18 {
            let offsetX = CGFloat((index * 173) % max(1, width - 300))
            let offsetY = CGFloat((index * 139) % max(1, height - 300))
            let green = 0.35 + CGFloat(index % 5) * 0.08
            context.setFillColor(red: 0.18, green: green, blue: 0.25, alpha: 0.85)
            context.fillEllipse(in: CGRect(x: offsetX, y: offsetY, width: 320, height: 220))
        }

        let image = try #require(context.makeImage())
        let output = NSMutableData()
        let destination = try #require(
            CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil)
        )

        let gpsDict: [CFString: Any] = [
            kCGImagePropertyGPSLatitude: 52.2297,
            kCGImagePropertyGPSLatitudeRef: "N",
            kCGImagePropertyGPSLongitude: 21.0122,
            kCGImagePropertyGPSLongitudeRef: "E"
        ]
        let exifAuxDict: [CFString: Any] = [
            kCGImagePropertyExifAuxSerialNumber: "SECRET-CAM-SERIAL-999",
            kCGImagePropertyExifAuxLensModel: "iPhone 17 Pro Main Camera"
        ]
        let exifDict: [CFString: Any] = [
            kCGImagePropertyExifUserComment: "Private home address note",
            kCGImagePropertyExifBodySerialNumber: "BODY-SERIAL-12345"
        ]

        let metadata: [CFString: Any] = [
            kCGImageDestinationLossyCompressionQuality: 0.95,
            kCGImagePropertyOrientation: 6,
            kCGImagePropertyGPSDictionary: gpsDict,
            kCGImagePropertyExifAuxDictionary: exifAuxDict,
            kCGImagePropertyExifDictionary: exifDict
        ]

        CGImageDestinationAddImage(destination, image, metadata as CFDictionary)
        #expect(CGImageDestinationFinalize(destination))
        return output as Data
    }
}
