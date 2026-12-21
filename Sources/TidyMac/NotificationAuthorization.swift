import Foundation
import UserNotifications

/// Whether TidyMac may post notifications. The settings are read and dropped here, off any actor: the SDK of Xcode 16
/// does not mark them `Sendable`, so only the status leaves.
func notificationAuthorization() async -> UNAuthorizationStatus {
    // Outside an app the center raises an exception. A test process has a bundle identifier but is not one.
    guard Bundle.main.bundleURL.pathExtension == "app" else { return .notDetermined }
    return await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
}
