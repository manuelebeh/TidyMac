import Foundation

enum Output {
    /// Version of the JSON the commands print. It changes when a key is removed or its meaning changes.
    static let schemaVersion = 1

    static func json<T: Encodable>(_ value: T) throws -> String {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return String(decoding: try encoder.encode(value), as: UTF8.self)
    }

    static func error(_ message: String) {
        endProgress()
        write(message + "\n")
    }

    /// A yes-or-no question for the error stream: the question first, the answers dim.
    static func question(_ text: String) -> String {
        let paint = Paint.stderr
        let answers = "[y/N] "
        guard text.hasSuffix(answers) else { return paint.bold(text) }
        return "\n" + paint.bold(String(text.dropLast(answers.count))) + " " + paint.dim(answers)
    }

    /// Prints a result, once the line of progress is gone.
    static func show(_ text: String) {
        endProgress()
        print(text)
    }

    /// Progress goes to the error stream, and only to a person: it never mixes with the results. Each step takes the
    /// place of the one before, unless the terminal cannot go back on its line.
    static func progress(_ step: String) {
        guard isatty(STDERR_FILENO) != 0 else { return }
        let step = plain(step)
        guard ProcessInfo.processInfo.environment["TERM"].map({ $0 != "dumb" }) == true else {
            write("Scanning: " + step + "\n")
            return
        }
        // Short enough not to wrap: only the last row of a wrapped line could be cleared. Measured before the colors.
        var size = winsize()
        let width = ioctl(STDERR_FILENO, TIOCGWINSZ, &size) == 0 && size.ws_col > 1 ? Int(size.ws_col) : 80
        lock.lock(); defer { lock.unlock() }
        // Turns a notch with each step, so a long one still shows the scan is alive.
        let frame = spinner[frameIndex % spinner.count]
        frameIndex += 1
        let paint = Paint.stderr
        let label = "\(frame) scanning  "
        let rest = String(step.prefix(max(width - 1 - label.count, 0)))
        write(clearLine + paint.accent(String(frame)) + paint.bold(" scanning") + "  " + paint.dim(rest))
        showingProgress = true
    }

    private static let spinner = Array("⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏")
    nonisolated(unsafe) private static var frameIndex = 0

    private static func endProgress() {
        lock.lock(); defer { lock.unlock() }
        if showingProgress { write(clearLine) }
        showingProgress = false
    }

    private static let clearLine = "\r\u{1b}[2K"
    private static let lock = NSLock()
    nonisolated(unsafe) private static var showingProgress = false

    private static func write(_ text: String) {
        FileHandle.standardError.write(Data(text.utf8))
    }

    /// Names come from the disk: a control character in one must not reach the terminal.
    static func plain(_ text: String) -> String {
        String(String.UnicodeScalarView(text.unicodeScalars.map { CharacterSet.controlCharacters.contains($0) ? "?" : $0 }))
    }
}

/// Keeps a key in the JSON, as `null`, when its value is unknown.
@propertyWrapper
struct Nullable<Value: Encodable>: Encodable {
    var wrappedValue: Value?

    // Declared so a memberwise initializer takes the value rather than the wrapper.
    init(wrappedValue: Value?) { self.wrappedValue = wrappedValue }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        if let wrappedValue { try container.encode(wrappedValue) } else { try container.encodeNil() }
    }
}
