import SwiftUI
import TidyCore

/// Notices Full Disk Access being granted while TidyMac is open. macOS sends no event for it, so the status is read
/// every two seconds until access is there. The read happens off the main thread and nothing else polls.
@MainActor
final class FullDiskAccessWatcher: ObservableObject {
    static let shared = FullDiskAccessWatcher()
    @Published private(set) var granted = Permissions.hasFullDiskAccess

    private init() {
        guard !granted else { return }
        Task {
            while true {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                if await readInBackground({ Permissions.hasFullDiskAccess }) == true { break }
            }
            granted = true
        }
    }
}
