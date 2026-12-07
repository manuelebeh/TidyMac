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
        FileHandle.standardError.write(Data((message + "\n").utf8))
    }

    /// Progress goes to the error stream, and only to a person: it never mixes with the results.
    static func progress(_ step: String) {
        if isatty(STDERR_FILENO) != 0 { error("Scanning: " + plain(step)) }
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
