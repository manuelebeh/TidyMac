import SwiftUI

/// The pieces of the Settings page: groups of rows in cards, as wide as the pages around them.
struct SettingsForm<Content: View>: View {
    /// The content is as tall as the page, which then has nothing to scroll.
    var fills = false
    @ViewBuilder var content: Content

    var body: some View {
        Group { if fills { page.frame(maxHeight: .infinity) } else { Scroller { page } } }
            .font(DS.Text.body).foregroundStyle(DS.ink)
    }

    private var page: some View {
        VStack(alignment: .leading, spacing: 22) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, DS.Size.margin).padding(.top, 4).padding(.bottom, 32)
    }
}

/// A title, a card holding the rows, and a note under it.
struct SettingsGroup<Content: View>: View {
    var title = ""
    var note = ""
    /// The card takes the height that is left, for a page with nothing to list.
    var fills = false
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !title.isEmpty { Text(title).font(DS.Text.strong).padding(.horizontal, 4).accessibilityAddTraits(.isHeader) }
            VStack(spacing: 0) { content }.frame(maxHeight: fills ? .infinity : nil).card()
            if !note.isEmpty { Text(note).font(DS.Text.small).foregroundStyle(DS.sub).lineSpacing(3).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 4) }
        }
    }
}

/// One setting: what it is, a line about it, and its control on the right.
struct SettingsRow<Control: View>: View {
    let title: String
    var detail = ""
    var symbol: String?
    var tint = DS.sub
    /// Text in red under the row, when something went wrong.
    var problem: String?
    /// The first row of a card has no line above it.
    var first = false
    @ViewBuilder var control: Control

    var body: some View {
        VStack(spacing: 0) {
            if !first { Hairline() }
            HStack(spacing: 14) {
                if let symbol { Image(systemName: symbol).font(.system(size: 14, weight: .medium)).foregroundStyle(tint).frame(width: 18).accessibilityHidden(true) }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                    if !detail.isEmpty { Text(detail).font(DS.Text.small).foregroundStyle(DS.sub).lineSpacing(2) }
                    if let problem { Text(problem).font(DS.Text.small).foregroundStyle(DS.dangerText) }
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                control
            }
            .padding(.horizontal, 16).padding(.vertical, 9).frame(minHeight: 46)
        }
    }
}

/// A setting that is on or off.
struct SwitchRow: View {
    let title: String
    var detail = ""
    var first = false
    @Binding var isOn: Bool

    var body: some View { SettingsRow(title: title, detail: detail, first: first) { Switch(label: title, isOn: $isOn) } }
}

/// Switches side by side in three columns, each column as wide as the others.
struct SwitchGrid: View {
    struct Entry: Identifiable { let id: String; let title: String; let isOn: Bool; let isLocked: Bool }
    let entries: [Entry]
    let flip: (String) -> Void

    var body: some View {
        let rows = stride(from: 0, to: entries.count, by: 3).map { Array(entries[$0..<min($0 + 3, entries.count)]) }
        VStack(spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.offset) { i, row in
                if i > 0 { Hairline() }
                HStack(spacing: 0) {
                    ForEach(0..<3, id: \.self) { column in
                        if column > 0 { Rectangle().fill(row.indices.contains(column) ? DS.line : .clear).frame(width: 1) }
                        if let entry = row[safe: column] {
                            HStack(spacing: 14) {
                                Text(entry.title).fixedSize(horizontal: false, vertical: true)
                                Spacer(minLength: 4)
                                Switch(label: entry.title, isOn: Binding(get: { entry.isOn }, set: { _ in flip(entry.id) })).disabled(entry.isLocked)
                            }
                            .padding(.horizontal, 16).padding(.vertical, 9).frame(maxWidth: .infinity, minHeight: 46)
                        } else {
                            Color.clear.frame(maxWidth: .infinity, maxHeight: 1)
                        }
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
