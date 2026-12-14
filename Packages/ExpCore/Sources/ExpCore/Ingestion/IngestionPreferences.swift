import Foundation

/// Privacy-first user preferences controlling which ingestion sources `exp` is allowed to read.
public struct IngestionPreferences: Codable, Hashable, Sendable {
    public var isCameraPhotosEnabled: Bool
    public var isScreenshotsEnabled: Bool
    public var isCalendarEnabled: Bool
    public var isInstagramEnabled: Bool

    public init(
        isCameraPhotosEnabled: Bool = true,
        isScreenshotsEnabled: Bool = true,
        isCalendarEnabled: Bool = true,
        isInstagramEnabled: Bool = false
    ) {
        self.isCameraPhotosEnabled = isCameraPhotosEnabled
        self.isScreenshotsEnabled = isScreenshotsEnabled
        self.isCalendarEnabled = isCalendarEnabled
        self.isInstagramEnabled = isInstagramEnabled
    }

    public func isAllowed(_ sourceType: IngestionSourceType) -> Bool {
        switch sourceType {
        case .cameraPhoto:
            return isCameraPhotosEnabled
        case .screenshot:
            return isScreenshotsEnabled
        case .calendar:
            return isCalendarEnabled
        case .instagram:
            return isInstagramEnabled
        case .manual:
            return true
        }
    }
}
