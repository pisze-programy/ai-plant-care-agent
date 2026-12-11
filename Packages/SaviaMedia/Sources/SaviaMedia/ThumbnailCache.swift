import CoreDomain
import Foundation

/// Actor-isolated bounded memory (`NSCache`) and disk cache for thumbnails and persistent plant photos.
/// Guarantees bounded memory across 1,000+ plant thumbnails under strict Swift 6 actor isolation.
public actor ThumbnailCache {
    public struct Limits: Equatable, Sendable {
        public let memoryCountLimit: Int
        public let memoryTotalCostBytes: Int
        public let diskBudgetBytes: Int

        public init(
            memoryCountLimit: Int = 400,
            memoryTotalCostBytes: Int = 40 * 1024 * 1024,
            diskBudgetBytes: Int = 100 * 1024 * 1024
        ) {
            self.memoryCountLimit = memoryCountLimit
            self.memoryTotalCostBytes = memoryTotalCostBytes
            self.diskBudgetBytes = diskBudgetBytes
        }

        public static let standard = Limits()
    }

    private let memoryCache: NSCache<NSString, NSData>
    private let diskCacheDirectory: URL
    private let persistentMediaDirectory: URL
    private let limits: Limits
    private let fileManager: FileManager

    public init(
        diskCacheDirectory: URL,
        persistentMediaDirectory: URL,
        limits: Limits = .standard
    ) {
        self.memoryCache = NSCache<NSString, NSData>()
        self.memoryCache.countLimit = limits.memoryCountLimit
        self.memoryCache.totalCostLimit = limits.memoryTotalCostBytes
        self.diskCacheDirectory = diskCacheDirectory
        self.persistentMediaDirectory = persistentMediaDirectory
        self.limits = limits
        self.fileManager = .default
    }

    /// Standard production cache using App Group storage for WidgetKit thumbnails + Caches dir.
    public static func standard() -> ThumbnailCache {
        let fileManager = FileManager.default
        let cachesBase = fileManager.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? fileManager.temporaryDirectory
        let diskCacheDir = cachesBase.appendingPathComponent(
            AppGroupConstants.thumbnailsCacheDirectoryName,
            isDirectory: true
        )

        let mediaBase: URL
        if let groupURL = fileManager.containerURL(
            forSecurityApplicationGroupIdentifier: AppGroupConstants.suiteName
        ) {
            mediaBase = groupURL
                .appendingPathComponent("Library/Application Support", isDirectory: true)
                .appendingPathComponent(AppGroupConstants.mediaDirectoryName, isDirectory: true)
        } else if let appSupport = fileManager.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first {
            mediaBase = appSupport.appendingPathComponent(
                AppGroupConstants.mediaDirectoryName,
                isDirectory: true
            )
        } else {
            mediaBase = fileManager.temporaryDirectory.appendingPathComponent(
                AppGroupConstants.mediaDirectoryName,
                isDirectory: true
            )
        }

        return ThumbnailCache(
            diskCacheDirectory: diskCacheDir,
            persistentMediaDirectory: mediaBase
        )
    }

    /// Stores a thumbnail in both the bounded memory cache and bounded disk cache.
    public func storeThumbnail(_ data: Data, forKey key: String) throws {
        let nsKey = key as NSString
        memoryCache.setObject(data as NSData, forKey: nsKey, cost: data.count)

        try ensureDirectory(diskCacheDirectory)
        let fileURL = diskFileURL(forKey: key)
        try data.write(to: fileURL, options: [.atomic])
        evictDiskCacheIfNeeded()
    }

    /// Reads a thumbnail from memory cache, falling back to disk cache or persistent media folder.
    public func thumbnail(forKey key: String) -> Data? {
        let nsKey = key as NSString
        if let cached = memoryCache.object(forKey: nsKey) {
            return cached as Data
        }

        let cacheURL = diskFileURL(forKey: key)
        if let diskData = try? Data(contentsOf: cacheURL) {
            memoryCache.setObject(diskData as NSData, forKey: nsKey, cost: diskData.count)
            touchFile(at: cacheURL)
            return diskData
        }

        let persistentThumbURL = photoDirectory(forId: key).appendingPathComponent("thumb.jpg")
        if let persistentData = try? Data(contentsOf: persistentThumbURL) {
            memoryCache.setObject(persistentData as NSData, forKey: nsKey, cost: persistentData.count)
            return persistentData
        }

        return nil
    }

    /// Persists full + thumbnail JPEGs in the App Group media folder and warms the thumbnail cache.
    public func savePhotoPair(_ pair: CompressedPhotoPair, photoId: String) throws {
        let photoDir = photoDirectory(forId: photoId)
        try ensureDirectory(photoDir)
        let fullURL = photoDir.appendingPathComponent("full.jpg")
        let thumbURL = photoDir.appendingPathComponent("thumb.jpg")
        try pair.fullData.write(to: fullURL, options: [.atomic])
        try pair.thumbData.write(to: thumbURL, options: [.atomic])
        try storeThumbnail(pair.thumbData, forKey: photoId)
    }

    /// Loads the full JPEG for a saved photo ID from local media storage.
    public func loadFullPhoto(photoId: String) -> Data? {
        let fullURL = photoDirectory(forId: photoId).appendingPathComponent("full.jpg")
        return try? Data(contentsOf: fullURL)
    }

    /// Deletes a single photo pair from memory, disk cache, and persistent storage.
    public func deletePhoto(photoId: String) {
        memoryCache.removeObject(forKey: photoId as NSString)
        try? fileManager.removeItem(at: diskFileURL(forKey: photoId))
        try? fileManager.removeItem(at: photoDirectory(forId: photoId))
    }

    /// Clears all memory and disk caches plus saved local plant photos (Account Deletion).
    public func eraseAllMedia() {
        memoryCache.removeAllObjects()
        try? fileManager.removeItem(at: diskCacheDirectory)
        try? fileManager.removeItem(at: persistentMediaDirectory)
    }

    /// Current total size on disk in the thumbnail cache directory (used for cache tests).
    public func currentDiskCacheBytes() -> Int {
        guard let urls = try? fileManager.contentsOfDirectory(
            at: diskCacheDirectory,
            includingPropertiesForKeys: [.fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else {
            return 0
        }
        return urls.reduce(0) { partial, url in
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            return partial + size
        }
    }

    private func photoDirectory(forId photoId: String) -> URL {
        persistentMediaDirectory.appendingPathComponent(sanitizeKey(photoId), isDirectory: true)
    }

    private func diskFileURL(forKey key: String) -> URL {
        diskCacheDirectory.appendingPathComponent("\(sanitizeKey(key)).jpg")
    }

    private func sanitizeKey(_ key: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        let cleaned = key.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" }
        return String(cleaned)
    }

    private func ensureDirectory(_ url: URL) throws {
        if !fileManager.fileExists(atPath: url.path) {
            try fileManager.createDirectory(at: url, withIntermediateDirectories: true)
        }
    }

    private func touchFile(at url: URL) {
        try? fileManager.setAttributes(
            [.modificationDate: Date()],
            ofItemAtPath: url.path
        )
    }

    private func evictDiskCacheIfNeeded() {
        guard let urls = try? fileManager.contentsOfDirectory(
            at: diskCacheDirectory,
            includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            return
        }

        struct CachedEntry {
            let url: URL
            let size: Int
            let modifiedAt: Date
        }

        var entries: [CachedEntry] = urls.map { url in
            let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            return CachedEntry(
                url: url,
                size: values?.fileSize ?? 0,
                modifiedAt: values?.contentModificationDate ?? .distantPast
            )
        }

        var totalBytes = entries.reduce(0) { $0 + $1.size }
        guard totalBytes > limits.diskBudgetBytes else { return }

        entries.sort { $0.modifiedAt < $1.modifiedAt }
        for entry in entries where totalBytes > limits.diskBudgetBytes {
            try? fileManager.removeItem(at: entry.url)
            totalBytes -= entry.size
        }
    }
}
