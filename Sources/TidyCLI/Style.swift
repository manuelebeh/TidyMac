import Foundation

/// How text output looks in a terminal. One face at one size: hierarchy comes from weight and color only, with no
/// boxes and no rules. Bold for what to read first, dim for what explains it, and three colors that always mean the
/// same thing: green for safe or done, amber for what to look at, red for what cannot be undone or failed.
///
/// Colors only reach a terminal. A pipe, a file, `NO_COLOR` or `TERM=dumb` get the same text without them;
/// `CLICOLOR_FORCE` keeps them in a pipe. JSON never has any.
struct Paint {
    let on: Bool
    /// Next steps for a person at a terminal, with or without colors. A pipe or a file never gets them.
    var hints = false

    static let plain = Paint(on: false)
    /// For what goes to standard output.
    static let stdout = Paint(on: wanted(for: STDOUT_FILENO), hints: isatty(STDOUT_FILENO) != 0)
    /// For progress, questions and messages, which go to the error stream.
    static let stderr = Paint(on: wanted(for: STDERR_FILENO))

    static func wanted(for descriptor: Int32, environment: [String: String] = ProcessInfo.processInfo.environment) -> Bool {
        // https://no-color.org: set and not empty.
        if let value = environment["NO_COLOR"], !value.isEmpty { return false }
        if let value = environment["CLICOLOR_FORCE"] ?? environment["FORCE_COLOR"], !value.isEmpty, value != "0" { return true }
        guard isatty(descriptor) != 0 else { return false }
        return environment["TERM"].map { $0 != "dumb" } ?? false
    }

    func bold(_ text: String) -> String { sgr("1", text) }
    func dim(_ text: String) -> String { sgr("2", text) }
    func green(_ text: String) -> String { sgr("32", text) }
    func amber(_ text: String) -> String { sgr("33", text) }
    func red(_ text: String) -> String { sgr("31", text) }
    func accent(_ text: String) -> String { sgr("36", text) }

    /// Basic colors, not exact ones: they follow the terminal's theme, light or dark.
    private func sgr(_ code: String, _ text: String) -> String {
        on && !text.isEmpty ? "\u{1b}[\(code)m\(text)\u{1b}[0m" : text
    }

    /// Between the parts of a line.
    var separator: String { dim(" · ") }

    /// "safe" or "review", in the color that says it.
    func level(_ level: String) -> String {
        switch level {
        case "safe": green(level)
        case "review": amber(level)
        default: level
        }
    }

    /// What removing does: only what cannot be put back stands out.
    func removal(_ removal: String) -> String {
        removal == "deleted for good" ? red(removal) : dim(removal)
    }

    /// Ticked or not, for an item a command would take.
    func mark(_ on: Bool) -> String { on ? green("●") : dim("○") }

    /// A meter of dots, lit for the part, dim for the rest. Reads without color too.
    func bar(_ fraction: Double, width: Int, color: (String) -> String) -> String {
        let share = fraction.isFinite ? min(max(fraction, 0), 1) : 0
        // Anything above nothing lights one dot, so a small part never looks absent.
        let lit = share > 0 ? max(1, Int((share * Double(width)).rounded())) : 0
        return color(String(repeating: "■", count: lit)) + dim(String(repeating: "·", count: width - lit))
    }

    /// What to type next, the way terminal tools print their keys: the command, then what it does, dim. A blank line
    /// first. Nothing when this is not a person's terminal.
    func hints(_ steps: [(command: String, label: String)]) -> [String] {
        guard hints, !steps.isEmpty else { return [] }
        return ["", steps.map { bold($0.command) + " " + dim($0.label) }.joined(separator: "   ")]
    }

    /// Green while there is room, amber when it gets tight, red when nearly full.
    func fill(_ fraction: Double) -> (String) -> String {
        if fraction >= 0.9 { red } else if fraction >= 0.75 { amber } else { green }
    }
}

/// A piece of a line: the text it measures, and how it looks.
struct Cell {
    let raw: String
    let painted: String
    var right = false

    init(_ raw: String, right: Bool = false, _ paint: (String) -> String = { $0 }) {
        self.raw = raw
        painted = paint(raw)
        self.right = right
    }

    /// Several parts as one, measured without their colors.
    init(joining parts: [Cell], with separator: String = " · ", paint: Paint) {
        let parts = parts.filter { !$0.raw.isEmpty }
        raw = parts.map(\.raw).joined(separator: separator)
        painted = parts.map(\.painted).joined(separator: separator == " · " ? paint.separator : separator)
    }
}

/// Columns lined up on what is visible, so colors never shift them.
enum Table {
    /// A column wider than this lets its long cells run over rather than push every row.
    static let widest = 40

    static func widths(_ rows: [[Cell]]) -> [Int] {
        let columns = rows.map(\.count).max() ?? 0
        return (0..<columns).map { column in
            min(rows.compactMap { $0.indices.contains(column) ? $0[column].raw.count : nil }.max() ?? 0, widest)
        }
    }

    static func line(_ row: [Cell], widths: [Int], indent: String = "  ", gap: String = "  ") -> String {
        var parts: [String] = []
        for (column, cell) in row.enumerated() {
            let room = max(widths.indices.contains(column) ? widths[column] - cell.raw.count : 0, 0)
            let padding = String(repeating: " ", count: room)
            let last = column == row.count - 1
            parts.append(cell.right ? padding + cell.painted : cell.painted + (last ? "" : padding))
        }
        var line = indent + parts.joined(separator: gap)
        while line.hasSuffix(" ") { line.removeLast() }
        return line
    }

    static func lines(_ rows: [[Cell]], indent: String = "  ", gap: String = "  ") -> [String] {
        let widths = widths(rows)
        return rows.map { line($0, widths: widths, indent: indent, gap: gap) }
    }
}

/// A report that prints as text for a person and as JSON for a script.
protocol TextReport: Encodable {
    func text(_ paint: Paint) -> String
}

extension TextReport {
    /// Without colors, as a pipe or a test gets it.
    var text: String { text(.plain) }
}

extension Output {
    static func show<Report: TextReport>(_ report: Report, json: Bool) throws {
        show(json ? try Output.json(report) : report.text(.stdout))
    }
}
