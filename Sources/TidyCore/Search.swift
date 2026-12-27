import Foundation

/// Finding a page, a tool or an app by a few letters, in any case, without its accents and with a slip of the finger.
public enum Search {
    /// How well `query` matches a name and the words around it: 0 is best, nil is no match.
    public static func rank(_ query: String, name: String, words: [String] = []) -> Int? {
        let asked = plain(query)
        guard !asked.isEmpty else { return 0 }
        let title = plain(name)
        if title.hasPrefix(asked) { return 0 }
        if title.contains(" " + asked) { return 1 }
        if title.contains(asked) { return 2 }
        let near = words.map(plain)
        if near.contains(where: { $0.hasPrefix(asked) || $0.contains(" " + asked) }) { return 3 }
        if near.contains(where: { $0.contains(asked) }) { return 4 }
        // One wrong, missing or extra letter, in words long enough for it to be a slip.
        guard asked.count >= 4 else { return nil }
        let parts = ([title] + near).flatMap { $0.split(separator: " ").map(String.init) }
        return parts.contains { isOneSlipAway(asked, $0) || ($0.count > asked.count && isOneSlipAway(asked, String($0.prefix(asked.count)))) } ? 5 : nil
    }

    static func plain(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .replacingOccurrences(of: "’", with: "'").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func isOneSlipAway(_ a: String, _ b: String) -> Bool {
        let (short, long) = a.count <= b.count ? (Array(a), Array(b)) : (Array(b), Array(a))
        guard long.count - short.count <= 1 else { return false }
        var i = 0
        while i < short.count, short[i] == long[i] { i += 1 }
        if i == short.count { return true }
        return short.count == long.count ? short[(i + 1)...] == long[(i + 1)...] : short[i...] == long[(i + 1)...]
    }
}

/// The order a list of results or of apps is shown in.
public enum ListOrder {
    public static func bySize(_ items: [ResultItem]) -> [ResultItem] {
        // The same order every time for equal sizes, or rows would swap places on each redraw.
        items.enumerated().sorted { ($0.element.size ?? 0, $1.offset) > ($1.element.size ?? 0, $0.offset) }.map(\.element)
    }

    public static func byName(_ items: [ResultItem]) -> [ResultItem] {
        items.enumerated().sorted {
            let order = $0.element.title.localizedStandardCompare($1.element.title)
            return order == .orderedSame ? $0.offset < $1.offset : order == .orderedAscending
        }.map(\.element)
    }

    /// A category as it is shown in one of Cleanup's two sections: only its items of that level, or nil when it has none.
    public static func part(of group: ResultGroup, level: SafetyLevel) -> ResultGroup? {
        var part = group
        part.items = group.items.filter { $0.level == level }
        return part.isEmpty ? nil : part
    }
}
