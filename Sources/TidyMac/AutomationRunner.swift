import AppKit
import TidyCore
import UserNotifications
import os

/// Runs Settings › Automations rules for `HealthMonitor` and Run Now.
/// "Ask before cleaning" posts what was found with a Clean button; "Clean automatically" cleans, then says what it removed.
/// A rule that deletes for good always asks; see `Automations.decide`.
@MainActor
final class AutomationRunner {
    static let shared = AutomationRunner()

    private var running: Set<UUID> = []
    /// The items each waiting notification announced. Forgotten on quit, so Clean then asks again.
    private var announced: [UUID: Set<String>] = [:]
    /// Notifications need a bundle id; `swift run` has none, so they are only printed there.
    private var center: UNUserNotificationCenter? { Bundle.main.bundleIdentifier == nil ? nil : .current() }

    /// `confirmed` is the notification's Clean button. Returns what happened, for Settings.
    @discardableResult
    func run(_ rule: Automations.Rule, confirmed: Bool = false) async -> String {
        guard running.insert(rule.id).inserted else { return String(localized: "Already running.") }
        defer { running.remove(rule.id) }
        let items = await Task.detached { await Automations.items(for: rule) }.value
        let toClean: [ResultItem]
        switch Automations.decide(rule, items: items, announced: confirmed ? announced.removeValue(forKey: rule.id) : nil) {
        case .nothing:
            return String(localized: "Nothing to clean.")
        case .ask(let ids):
            let size = items.reduce(0) { $0 + ($1.size ?? 0) }
            let found = size > 0 ? FileSize.format(size) : String(localized: "\(items.count) items")
            if center != nil, await notificationAuthorization() == .denied {
                return String(localized: "Found \(found), but notifications are off, so TidyMac cannot ask you. Nothing was cleaned.")
            }
            // macOS can also refuse a notification without anyone having turned them off.
            guard await post(id: "automation:\(rule.id)", title: rule.name, body: String(localized: "\(found) of junk is ready to clean."),
                             category: "automation", info: ["rule": rule.id.uuidString]) else {
                return String(localized: "Found \(found), but the notification could not be sent, so TidyMac cannot ask you. Nothing was cleaned.")
            }
            announced[rule.id] = ids
            return String(localized: "Found \(found). Waiting for you to clean it from the notification.")
        case .clean(let confirmedItems):
            toClean = confirmedItems
        }

        let report = await Task.detached { await Executor.run(toClean) }.value
        var body = (report.summary.isEmpty ? String(localized: "\(report.succeeded.count) items done") : report.summary) + "."
        if let reclaimed = report.reclaimed { body += String(localized: " \(FileSize.format(reclaimed)) of disk space freed.") }
        if !report.failed.isEmpty { body += String(localized: " \(report.failed.count) items could not be removed.") }
        // Clicking the result opens History, which counts the run.
        await post(id: "automation:\(rule.id)", title: rule.name, body: body, category: nil, info: ["key": "automation", "target": "activity"])
        return body
    }

    /// False when macOS did not take the notification.
    @discardableResult
    private func post(id: String, title: String, body: String, category: String?, info: [String: String]) async -> Bool {
        guard center != nil else { Log.alerts.notice("automation: \(title, privacy: .private) - \(body, privacy: .private)"); return true }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        if let category { content.categoryIdentifier = category }
        content.userInfo = info
        do {
            // Asked for again: Swift 6.1 refuses to send the one held on the main actor.
            try await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
            return true
        } catch {
            return false
        }
    }
}
