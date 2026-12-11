import Foundation

/// Shared app constants for App Groups, storage, and StoreKit product IDs.
public enum AppGroupConstants {
    public static let suiteName = "group.com.piszeprogramy.savia"
    public static let appLanguageKey = "app_language"
    public static let measurementUnitKey = "measurement_unit"
    public static let mediaDirectoryName = "SaviaMedia"
    public static let thumbnailsCacheDirectoryName = "SaviaThumbnails"
    public static let databaseFileName = "savia.sqlite"
    public static let backupsDirectoryName = "SaviaBackups"
    public static let maxLocalBackupSnapshots = 7
    public static let maxFullJPEGBytes = 350_000
    public static let maxThumbJPEGBytes = 50_000
    public static let maxFullLongEdgePx = 1600
    public static let maxThumbLongEdgePx = 360

    public enum SubscriptionProductID {
        public static let monthlyPro = "com.piszeprogramy.savia.pro.monthly"
        public static let annualPro = "com.piszeprogramy.savia.pro.annual"
        public static let all: [String] = [monthlyPro, annualPro]
    }
}
