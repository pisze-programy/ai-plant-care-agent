import CoreDomain
import Dependencies
import DependenciesMacros
import Foundation

/// TCA / swift-dependencies interface for silent photo compression and bounded thumbnail caching.
@DependencyClient
public struct MediaClient: Sendable {
    public var compress: @Sendable (_ imageData: Data) async throws -> CompressedPhotoPair
    public var savePhotoPair: @Sendable (_ pair: CompressedPhotoPair, _ photoId: String) async throws -> Void
    public var loadThumbnail: @Sendable (_ photoId: String) async -> Data?
    public var loadFullPhoto: @Sendable (_ photoId: String) async -> Data?
    public var cacheThumbnail: @Sendable (_ data: Data, _ photoId: String) async throws -> Void
    public var deletePhoto: @Sendable (_ photoId: String) async -> Void
    public var eraseAllMedia: @Sendable () async -> Void
}

extension MediaClient {
    public static func live(
        compressor: ImageCompressor = ImageCompressor(),
        cache: ThumbnailCache = .standard()
    ) -> MediaClient {
        MediaClient(
            compress: { imageData in
                try compressor.compress(imageData: imageData)
            },
            savePhotoPair: { pair, photoId in
                try await cache.savePhotoPair(pair, photoId: photoId)
            },
            loadThumbnail: { photoId in
                await cache.thumbnail(forKey: photoId)
            },
            loadFullPhoto: { photoId in
                await cache.loadFullPhoto(photoId: photoId)
            },
            cacheThumbnail: { data, photoId in
                try await cache.storeThumbnail(data, forKey: photoId)
            },
            deletePhoto: { photoId in
                await cache.deletePhoto(photoId: photoId)
            },
            eraseAllMedia: {
                await cache.eraseAllMedia()
            }
        )
    }
}

extension MediaClient: DependencyKey {
    public static var liveValue: MediaClient {
        .live()
    }

    public static var previewValue: MediaClient {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("SaviaPreviewMedia", isDirectory: true)
        let cache = ThumbnailCache(
            diskCacheDirectory: tempRoot.appendingPathComponent("thumbs", isDirectory: true),
            persistentMediaDirectory: tempRoot.appendingPathComponent("photos", isDirectory: true)
        )
        return .live(cache: cache)
    }
}

extension DependencyValues {
    public var mediaClient: MediaClient {
        get { self[MediaClient.self] }
        set { self[MediaClient.self] = newValue }
    }
}
