import SwiftUI
import TidyCore

/// All Tools: every check on its own, by area, with favorites on top. A tool runs inside its page, so the sidebar shows
/// where it lives and its results stay there.
struct MyToolsScreen: View {
    @ObservedObject var app: AppState
    @AppStorage("TidyMac.favoriteTools") private var favoritesRaw = ""
    @State private var query = ""

    private var favorites: Set<String> { favoritesRaw.isEmpty && app.demo ? ["aiClutter", "uninstaller"] : Set(favoritesRaw.split(separator: ",").map(String.init)) }

    private struct Group: Identifiable { let id: String; let title: String; let tools: [Tool] }

    /// In the order they are read. Screen cleaning belongs to no page.
    private static let areas: [(module: Module, title: String)] = [
        (.cleanup, String(localized: "Free Up Space")), (.clutter, Module.clutter.name), (.applications, Module.applications.name),
        (.performance, Module.performance.name), (.protection, Module.protection.name), (.smartCare, String(localized: "Screen")),
    ]

    private static let order = ["systemJunk", "developerJunk", "aiClutter", "deviceFiles", "mailAttachments", "trashBin", "externalDrives", "laof", "duplicateFinder", "similarImages", "downloads",
                                "uninstaller", "updateApps", "leftovers", "loginItems", "backgroundItems", "maintenanceTasks", "timeMachineSnapshot", "securitySettings", "malwareFinder", "privacyItems",
                                "applicationPermissions", "screenCleaning"]

    /// A search looks in the names, the lines and the words around them.
    static func matches(_ tool: Tool, _ query: String) -> Bool {
        let look = ToolLook.of(tool)
        return tool.matches(query) || Search.rank(query, name: tool.title, words: [look.line] + ToolLook.words(tool.id)) != nil
    }

    private var groups: [Group] {
        let shown = Toolbox.tools.filter { Self.matches($0, query) }.sorted { (Self.order.firstIndex(of: $0.id) ?? 99) < (Self.order.firstIndex(of: $1.id) ?? 99) }
        let pinned = shown.filter { favorites.contains($0.id) }
        return (pinned.isEmpty ? [] : [Group(id: "favorites", title: String(localized: "Favorites"), tools: pinned)])
            + Self.areas.map { area in Group(id: area.module.rawValue, title: area.title, tools: shown.filter { $0.module == area.module.rawValue }) }.filter { !$0.tools.isEmpty }
    }

    /// Two columns of about the same height, each area whole.
    private var columns: [[Group]] {
        let groups = groups
        func height(_ g: Group) -> Double { Double(g.tools.count) * 54.5 + 42 }
        let half = groups.reduce(0) { $0 + height($1) } / 2
        var left: [Group] = [], right: [Group] = [], sum = 0.0
        for group in groups {
            if right.isEmpty, left.isEmpty || sum + height(group) * 0.5 <= half { left.append(group); sum += height(group) } else { right.append(group) }
        }
        return [left, right]
    }

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: Module.myTools.name, subtitle: Module.myTools.tagline) { EmptyView() }
            VStack(alignment: .leading, spacing: 16) {
                SearchField(prompt: String(localized: "Search for a tool"), text: $query).frame(width: 260)
                if groups.isEmpty {
                    EmptyState(art: .rows, symbol: "magnifyingglass", title: String(localized: "No tool matches “\(query.trimmingCharacters(in: .whitespaces))”"),
                               message: String(localized: "Try another word, like cache, duplicates or Docker."), actionTitle: String(localized: "Clear the Search")) { query = "" }
                        .padding(.bottom, 44).frame(maxHeight: .infinity)
                } else {
                    Scroller {
                        HStack(alignment: .top, spacing: 16) {
                            ForEach(Array(columns.enumerated()), id: \.offset) { _, column in
                                VStack(spacing: 16) { ForEach(column) { section($0) } }.frame(maxWidth: .infinity)
                            }
                        }
                        .padding(.bottom, 28)
                    }
                }
            }
            .padding(.horizontal, DS.Size.margin).padding(.top, 4).frame(maxHeight: .infinity, alignment: .top)
        }
    }

    private func section(_ group: Group) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(group.title).font(DS.Text.smallStrong).foregroundStyle(DS.sub).padding(.horizontal, 4).accessibilityAddTraits(.isHeader)
            VStack(spacing: 0) {
                ForEach(Array(group.tools.enumerated()), id: \.element.id) { i, tool in
                    if i > 0 { Hairline() }
                    ToolRow(tool: tool, last: last(tool), favorite: favorites.contains(tool.id), star: { toggleFavorite(tool) }) { app.openTool(tool.id) }
                }
            }
            .card()
        }
    }

    /// When the tool last ran, alone or with its whole page.
    private func last(_ tool: Tool) -> String {
        guard tool.isScan, let module = Module(rawValue: tool.module) else { return "" }
        if app.demo { return ["mailAttachments": String(localized: "never"), "externalDrives": relative(Date().addingTimeInterval(-22 * 86_400)), "maintenanceTasks": relative(Date().addingTimeInterval(-62 * 86_400))][tool.id] ?? relative(Date().addingTimeInterval(-360)) }
        // External drives are only read by their own tool, and login items when someone opens them.
        let withPage = ["externalDrives", "loginItems"].contains(tool.id) ? nil : ScanMemory.last(module)?.date
        guard let date = [ToolHistory.lastScan(tool.id), withPage].compactMap({ $0 }).max() else { return String(localized: "never") }
        return relative(date)
    }

    private func toggleFavorite(_ t: Tool) {
        var f = favorites
        if f.contains(t.id) { f.remove(t.id) } else { f.insert(t.id) }
        animate(Motion.fold) { favoritesRaw = f.isEmpty ? "," : f.sorted().joined(separator: ",") }
    }
}

struct ToolRow: View {
    let tool: Tool
    let last: String
    let favorite: Bool
    let star: () -> Void
    let open: () -> Void

    var body: some View {
        let look = ToolLook.of(tool)
        HStack(spacing: 0) {
            Button(action: open) {
                HStack(spacing: 12) {
                    Image(systemName: look.symbol).font(.system(size: 14, weight: .medium)).foregroundStyle(DS.sub).frame(width: 19).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(tool.title).font(DS.Text.strong)
                        Text(look.line).font(DS.Text.small).foregroundStyle(DS.sub)
                    }
                    .lineLimit(1)
                    Spacer(minLength: 8)
                    Text(last).font(DS.Text.small).foregroundStyle(DS.sub).lineLimit(1).fixedSize()
                }
                .padding(.leading, 14).padding(.vertical, 9)
            }
            .buttonStyle(RowButton(radius: 0)).help(tool.description)
            .accessibilityElement(children: .combine)
            Button(action: star) {
                Image(systemName: favorite ? "star.fill" : "star").font(.system(size: 13, weight: .medium)).foregroundStyle(favorite ? DS.accent : DS.ter).frame(width: 42).frame(maxHeight: .infinity)
            }
            .buttonStyle(RowButton())
            .accessibilityLabel(Text("Favorite: \(tool.title)")).accessibilityAddTraits(favorite ? .isSelected : [])
        }
        .fixedSize(horizontal: false, vertical: true)
        .hoverRow()
    }
}

enum ToolHistory {
    static let key = "TidyMac.toolScans"
    static func markScanned(_ id: String) {
        var d = UserDefaults.standard.dictionary(forKey: key) as? [String: Date] ?? [:]
        d[id] = Date()
        UserDefaults.standard.set(d, forKey: key)
    }
    static func lastScan(_ id: String) -> Date? { (UserDefaults.standard.dictionary(forKey: key) as? [String: Date])?[id] }
}
