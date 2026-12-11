import AppKit
import Foundation
import TidyCore

/// The apps that can be asked to quit, as in the app's own window.
enum OpenApps {
    static func current() -> [AppTerminator.App] {
        NSWorkspace.shared.runningApplications.filter {
            !$0.isTerminated && AppTerminator.canBeAsked(hasDockIcon: $0.activationPolicy == .regular,
                                                         isBackgroundOnly: $0.activationPolicy == .prohibited,
                                                         bundleID: $0.bundleIdentifier, bundleURL: $0.bundleURL)
        }.map {
            AppTerminator.App(pid: $0.processIdentifier, name: $0.localizedName ?? "", bundleID: $0.bundleIdentifier,
                              bundleURL: $0.bundleURL)
        }
    }
}
