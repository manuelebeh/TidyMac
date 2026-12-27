import Network
import SwiftUI

/// Whether this Mac has a way out to the network, as macOS sees it. It asks nothing of anyone.
@MainActor
final class NetworkWatcher: ObservableObject {
    static let shared = NetworkWatcher()
    @Published private(set) var isOffline = false
    private let monitor = NWPathMonitor()

    private init() {
        monitor.pathUpdateHandler = { [weak self] path in
            let offline = path.status != .satisfied
            Task { @MainActor in self?.isOffline = offline }
        }
        monitor.start(queue: DispatchQueue(label: "TidyMac.network"))
    }
}
