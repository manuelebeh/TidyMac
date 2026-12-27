import SwiftUI
import TidyCore
import UserNotifications

/// Settings › Automations: rules that clean on a schedule or when something happens on the Mac. A rule is changed in its
/// own row.
struct AutomationSettingsView: View {
    @State private var rules: [Automations.Rule]
    @State private var editing: UUID?
    /// The rule being changed. It only runs that way once Done is clicked, or the page left.
    @State private var draft: Automations.Rule?
    /// Just added: off until its first Done.
    @State private var added: Set<UUID> = []
    @State private var results: [UUID: String] = [:]
    @State private var running: Set<UUID> = []
    @State private var authorization: UNAuthorizationStatus?
    private let demo: Bool

    /// `stage` is what the demo shows; its rules are its own and are not kept.
    init(stage: DemoStage? = nil) {
        demo = stage != nil
        guard let stage else { _rules = State(initialValue: Automations.load()); return }
        let weekly = Automations.Rule(name: String(localized: "Weekly Cleanup"), trigger: .schedule(.init(weekday: 1)), categories: ["user-cache", "user-logs", "ai-junk"])
        var low = Automations.Rule(name: String(localized: "Low Disk Space"), trigger: .freeSpaceBelow(10_000_000_000), categories: ["user-cache", "user-logs", "xcode"], mode: .auto)
        low.enabled = false
        _rules = State(initialValue: stage.noRules ? [] : [weekly, low])
        _editing = State(initialValue: stage.editsRule && !stage.noRules ? weekly.id : nil)
    }

    var body: some View {
        SettingsForm {
            if authorization == .denied {
                SettingsGroup {
                    SettingsRow(title: String(localized: "Notifications are turned off for TidyMac."), detail: String(localized: "Rules that ask before cleaning cannot reach you."), symbol: "exclamationmark.triangle", tint: DS.caution, first: true) {
                        Button("Open System Settings") { SystemActions(demo: demo).open(SettingsPane.notifications) }.buttonStyle(.small)
                    }
                }
            }
            SettingsGroup(title: String(localized: "Rules"),
                          note: String(localized: "Rules run while TidyMac or its menu is running. A scheduled run missed while the Mac was off happens at the next check. Nothing that needs your administrator password runs automatically.")) {
                if rules.isEmpty {
                    EmptyState(art: .rows, symbol: "clock", title: String(localized: "No automation"), message: String(localized: "Add a rule to clean on a schedule, or when your Mac needs it.")) {
                        addMenu(String(localized: "Add Rule"), primary: true).padding(.top, 16)
                    }
                    .padding(.vertical, 120)
                } else {
                    ForEach(Array(rules.enumerated()), id: \.element.id) { i, rule in row(rule, first: i == 0) }
                    SettingsRow(title: String(localized: "New rule"), detail: String(localized: "On a schedule, or when your Mac needs it.")) { addMenu(String(localized: "Add Rule")) }
                }
            }
        }
        .onChange(of: rules) { if !demo { Automations.save($0) } }
        .onDisappear { if keepDraft(), !demo { Automations.save(rules) } }
        .task {
            guard !demo, Bundle.main.bundleIdentifier != nil else { return }
            authorization = await notificationAuthorization()
        }
    }

    private func row(_ rule: Automations.Rule, first: Bool) -> some View {
        let isOpen = editing == rule.id
        return VStack(spacing: 0) {
            SettingsRow(title: rule.name, detail: rule.summary, first: first) {
                HStack(spacing: 14) {
                    Button(isOpen ? String(localized: "Done") : String(localized: "Edit")) { animate(Motion.fold) { isOpen ? finish(rule.id) : edit(rule.id) } }.buttonStyle(.small)
                    Switch(label: rule.name, isOn: Binding(get: { rule.enabled }, set: { on in update(rule.id) { $0.enabled = on } }))
                }
            }
            .contextMenu { Button("Delete", role: .destructive) { delete(rule.id) } }
            if isOpen {
                RuleEditor(rule: rule, isNew: false, save: { draft = $0 }, delete: { delete(rule.id) },
                           run: { runNow(rule.id) }, isRunning: running.contains(rule.id), result: results[rule.id])
                    .padding(.horizontal, 16).padding(.bottom, 14)
                    .transition(.opacity)
            }
        }
    }

    @ViewBuilder private func addMenu(_ title: String, primary: Bool = false) -> some View {
        AddRuleMenu(title: title, primary: primary, presets: Self.presets) { rule in
            animate(Motion.fold) {
                var rule = rule
                rule.enabled = false
                keepDraft()
                rules.append(rule); added.insert(rule.id); editing = rule.id
            }
        }
    }

    private func edit(_ id: UUID) { keepDraft(); editing = id }

    private func finish(_ id: UUID) {
        keepDraft()
        if added.remove(id) != nil { update(id) { $0.enabled = true } }
        editing = nil
    }

    /// Whether there was something to keep.
    @discardableResult private func keepDraft() -> Bool {
        guard let kept = draft else { return false }
        draft = nil
        update(kept.id) { r in let on = r.enabled; r = kept; r.enabled = on }
        return true
    }

    private func update(_ id: UUID, _ change: (inout Automations.Rule) -> Void) {
        guard let i = rules.firstIndex(where: { $0.id == id }) else { return }
        var rule = rules[i]
        change(&rule)
        if rule != rules[i] { rules[i] = rule }
    }

    /// Follows the rule's mode, so a rule that asks first only posts what it found.
    private func runNow(_ id: UUID) {
        keepDraft()
        guard let rule = rules.first(where: { $0.id == id }), running.insert(id).inserted else { return }
        results[id] = nil
        Task {
            if demo { try? await Task.sleep(nanoseconds: 1_200_000_000); results[id] = String(localized: "Nothing to clean.") } else { results[id] = await AutomationRunner.shared.run(rule) }
            running.remove(id)
        }
    }

    private func delete(_ id: UUID) {
        animate(Motion.fold) { rules.removeAll { $0.id == id } }
        results[id] = nil
        if draft?.id == id { draft = nil }
        if editing == id { editing = nil }
    }

    /// One starting point per trigger; each opens in its row.
    static let presets: [(name: String, rule: () -> Automations.Rule)] = [
        (String(localized: "Weekly Cleanup"), { .init(name: String(localized: "Weekly Cleanup"), trigger: .schedule(.init()), categories: ["user-cache", "user-logs", "ai-junk", "broken-prefs"]) }),
        (String(localized: "When Free Space Is Low"), { .init(name: String(localized: "Low Disk Space"), trigger: .freeSpaceBelow(10_000_000_000), categories: ["user-cache", "user-logs", "xcode", "ai-junk"]) }),
        (String(localized: "When Trash Gets Too Big"), { .init(name: String(localized: "Empty Trash"), trigger: .trashOver(5_000_000_000), categories: ["trash"]) }),
        (String(localized: "When an External Drive Is Almost Full"), { .init(name: String(localized: "Full External Drive"), trigger: .driveAlmostFull, categories: ["trash"]) }),
        (String(localized: "When a Drive Is Connected"), { .init(name: String(localized: "Drive Connected"), trigger: .driveConnected, categories: ["trash"]) }),
    ]
}

/// "Add Rule": the starting points in a menu.
private struct AddRuleMenu: View {
    let title: String, primary: Bool
    let presets: [(name: String, rule: () -> Automations.Rule)]
    let add: (Automations.Rule) -> Void
    @Environment(\.still) private var still

    var body: some View {
        let style = PillButton(kind: primary ? .primary : .secondary, small: !primary)
        if still { Button(title) {}.buttonStyle(style) } else {
            Menu(title) { ForEach(presets, id: \.name) { preset in Button(preset.name) { add(preset.rule()) } } }.menuStyle(.button).buttonStyle(style).menuIndicator(.hidden).fixedSize()
        }
    }
}

/// Changes one rule, in its row. What is changed is given back at once, as long as it makes a rule that can run.
struct RuleEditor: View {
    @State var rule: Automations.Rule
    let isNew: Bool
    let save: (Automations.Rule) -> Void
    let delete: () -> Void
    var run: (() -> Void)?
    var isRunning = false
    var result: String?
    @Environment(\.still) private var still

    private enum Kind: CaseIterable {
        case schedule, freeSpace, trash, driveFull, driveConnected

        var title: String {
            switch self {
            case .schedule: String(localized: "On a Schedule")
            case .freeSpace: String(localized: "Free Space Is Below")
            case .trash: String(localized: "Trash Size Exceeds")
            case .driveFull: String(localized: "An External Drive Is Almost Full")
            case .driveConnected: String(localized: "A Drive Is Connected")
            }
        }
    }

    private let freeSpaceOptions: [Int64] = [5, 10, 20, 50].map { $0 * 1_000_000_000 }
    private let trashOptions: [Int64] = [1, 2, 5, 10, 20].map { $0 * 1_000_000_000 }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            line(String(localized: "Name")) {
                if still { Text(rule.name).foregroundStyle(DS.sub) } else {
                    TextField("Name", text: $rule.name).textFieldStyle(.plain).multilineTextAlignment(.trailing).padding(.horizontal, 10).frame(width: 220, height: 28)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(DS.card))
                }
            }
            pick(String(localized: "When"), kind.wrappedValue.title, Kind.allCases, \.title, kind)
            trigger
            pick(String(localized: "Before cleaning"), deletesForGood || rule.mode == .ask ? String(localized: "Ask") : String(localized: "Do not ask"), deletesForGood ? [Automations.Mode.ask] : [.ask, .auto],
                 { $0 == .ask ? String(localized: "Ask") : String(localized: "Do not ask") }, $rule.mode)
            Text("Clean").font(DS.Text.smallStrong).foregroundStyle(DS.sub).padding(.top, 8).padding(.bottom, 7)
            FlowLayout(spacing: 6, alignment: .leading) {
                ForEach(CleanupEngine.categories.filter { CleanupEngine.unattended.contains($0.id) }, id: \.id) { c in chip(c.id, c.title) }
            }
            Text(note).font(DS.Text.small).foregroundStyle(DS.sub).lineSpacing(3).fixedSize(horizontal: false, vertical: true).padding(.top, 11)
            if let result { Text(result).font(DS.Text.small).fixedSize(horizontal: false, vertical: true).padding(.top, 6) }
            HStack(spacing: 8) {
                Button("Delete Rule", action: delete).buttonStyle(LinkButton(color: DS.dangerText, small: true))
                Spacer()
                if let run { Button(isRunning ? String(localized: "Running...") : String(localized: "Run Now"), action: run).buttonStyle(PillButton(kind: .onCard, small: true)).disabled(isRunning) }
            }
            .padding(.top, 11)
        }
        .font(DS.Text.body)
        .padding(.horizontal, 14).padding(.top, 4).padding(.bottom, 12)
        .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(DS.fill))
        .onChange(of: rule) { rule in
            if deletesForGood, rule.mode != .ask { self.rule.mode = .ask; return }
            if !rule.categories.isEmpty, !rule.name.trimmingCharacters(in: .whitespaces).isEmpty { save(rule) }
        }
    }

    @ViewBuilder private var trigger: some View {
        switch kind.wrappedValue {
        case .schedule:
            let frequencies: [Automations.Frequency] = [.daily, .weekly, .monthly]
            pick(String(localized: "Repeat"), Self.name(schedule.wrappedValue.frequency), frequencies, Self.name, schedule.frequency)
            if schedule.wrappedValue.frequency == .weekly {
                pick(String(localized: "Day"), Calendar.current.weekdaySymbols[schedule.wrappedValue.weekday - 1], [2, 3, 4, 5, 6, 7, 1], { Calendar.current.weekdaySymbols[$0 - 1] }, schedule.weekday)
            }
            if schedule.wrappedValue.frequency == .monthly { pick(String(localized: "On day"), "\(schedule.wrappedValue.day)", Array(1...28), { "\($0)" }, schedule.day) }
            pick(String(localized: "At"), Self.hour(schedule.wrappedValue.hour), Array(0..<24), Self.hour, schedule.hour)
        case .freeSpace: pick(String(localized: "Limit"), FileSize.format(limit.wrappedValue), freeSpaceOptions, FileSize.format, limit)
        case .trash:
            pick(String(localized: "Limit"), FileSize.format(limit.wrappedValue), trashOptions, FileSize.format, limit)
            if !TrashSize.shared.isReadable { Text("Allow Full Disk Access so TidyMac can measure the Trash.").font(DS.Text.small).foregroundStyle(DS.caution) }
        case .driveFull, .driveConnected: EmptyView()
        }
    }

    private func line<Control: View>(_ title: String, @ViewBuilder _ control: () -> Control) -> some View {
        HStack(spacing: 12) { Text(title); Spacer(minLength: 8); control() }.frame(height: 38)
    }

    private func pick<Value: Hashable>(_ title: String, _ value: String, _ values: [Value], _ name: @escaping (Value) -> String, _ selection: Binding<Value>) -> some View {
        line(title) { PickButton(label: title, value: value, onCard: true) { Choices(values: values, title: name, selection: selection) } }
    }

    private func chip(_ id: String, _ title: String) -> some View {
        let on = rule.categories.contains(id)
        return Button { animate(Motion.toggle) { if on { rule.categories.removeAll { $0 == id } } else { rule.categories.append(id) } } } label: {
            Text(title).font(DS.Text.smallMedium).foregroundStyle(on ? .white : DS.ink).padding(.horizontal, 11).frame(height: 27).background(Capsule().fill(on ? DS.accent : DS.card))
        }
        .buttonStyle(RowButton(radius: 14))
        // A rule cleans something: its last category stays.
        .disabled(on && rule.categories.count == 1)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private var note: String {
        if deletesForGood { return String(localized: "Trash Bins includes the Trash on connected drives. Those files are deleted for good, so TidyMac always asks first.") }
        return rule.mode == .ask ? String(localized: "A notification says how much was found; nothing is removed until you click Clean.")
            : String(localized: "TidyMac cleans the safe items right away, then tells you what it removed.")
    }

    private var deletesForGood: Bool { !CleanupEngine.permanent.isDisjoint(with: rule.categories) }

    private static func name(_ f: Automations.Frequency) -> String {
        switch f {
        case .daily: String(localized: "Every day")
        case .weekly: String(localized: "Every week")
        case .monthly: String(localized: "Every month")
        }
    }

    nonisolated static func hour(_ h: Int) -> String { String(format: "%02d:00", h) }

    private var kind: Binding<Kind> {
        Binding(get: {
            switch rule.trigger {
            case .schedule: .schedule
            case .freeSpaceBelow: .freeSpace
            case .trashOver: .trash
            case .driveAlmostFull: .driveFull
            case .driveConnected: .driveConnected
            }
        }, set: { k in
            switch k {
            case .schedule: rule.trigger = .schedule(.init())
            case .freeSpace: rule.trigger = .freeSpaceBelow(10_000_000_000)
            case .trash: rule.trigger = .trashOver(5_000_000_000)
            case .driveFull: rule.trigger = .driveAlmostFull
            case .driveConnected: rule.trigger = .driveConnected
            }
        })
    }

    private var schedule: Binding<Automations.Schedule> {
        Binding(get: {
            if case .schedule(let s) = rule.trigger { return s }
            return .init()
        }, set: { rule.trigger = .schedule($0) })
    }

    private var limit: Binding<Int64> {
        Binding(get: {
            switch rule.trigger {
            case .freeSpaceBelow(let l), .trashOver(let l): l
            case .schedule, .driveAlmostFull, .driveConnected: 0
            }
        }, set: { l in
            if case .trashOver = rule.trigger { rule.trigger = .trashOver(l) } else { rule.trigger = .freeSpaceBelow(l) }
        })
    }
}

extension Automations.Rule {
    /// "Every week, on Sunday at 10:00, asks first".
    var summary: String {
        let when: String
        switch trigger {
        case .schedule(let s):
            let at = RuleEditor.hour(s.hour)
            switch s.frequency {
            case .daily: when = String(localized: "Every day at \(at)")
            case .weekly: when = String(localized: "Every week, on \(Calendar.current.weekdaySymbols[s.weekday - 1]) at \(at)")
            case .monthly: when = String(localized: "Every month, on day \(s.day) at \(at)")
            }
        case .freeSpaceBelow(let l): when = String(localized: "Free space falls below \(FileSize.format(l))")
        case .trashOver(let l): when = String(localized: "The Trash exceeds \(FileSize.format(l))")
        case .driveAlmostFull: when = String(localized: "An external drive is almost full")
        case .driveConnected: when = String(localized: "A drive is connected")
        }
        return Automations.asksFirst(self) ? String(localized: "\(when), asks first") : String(localized: "\(when), cleans without asking")
    }
}
