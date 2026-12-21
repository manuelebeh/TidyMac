import UserNotifications

/// Whether TidyMac may post notifications. The settings are read and dropped here, off any actor: the SDK of Xcode 16
/// does not mark them `Sendable`, so only the status leaves.
func notificationAuthorization() async -> UNAuthorizationStatus {
    await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
}
