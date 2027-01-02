import Foundation

/// Decodes JSON like `JSONSerialization`, and reads two small mistakes that
/// are only in the text, not in the structure:
///
/// - half an emoji: programs that cut a title by its length can write
///   `"Beach trip \ud83d"`, the first half without the second one
/// - bytes that are no UTF-8
///
/// Both become U+FFFD ("�"). Without this, one such title made the whole export
/// unreadable, and a new download gives the same file again. The repair must
/// never lose a message without a word, so these still throw: a file that is cut
/// off, a broken name of a field, a broken word that says what a message is
/// ("user"), and a block of the same byte (a damaged disk).
enum LenientJSON {
    /// The repair needs about ten copies of the data for a moment, too many for
    /// a phone when one chat or file is bigger than this. Ordinary chats are far smaller.
    static let largestRepair = 40_000_000

    static func object(with data: Data) throws -> Any {
        do {
            return try JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed)
        } catch {
            guard let repaired = repaired(data) else { throw error }
            let object = try JSONSerialization.jsonObject(with: repaired, options: .fragmentsAllowed)
            guard structureIsWhole(in: object) else { throw error }
            return object
        }
    }

    /// The name of a field that was cut out of its object. Never repaired.
    static func name(with data: Data) throws -> String? {
        try JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed) as? String
    }

    /// Fields that say who wrote a message, what it is and where it belongs.
    private static let decidingFields: Set<String> = [
        "role", "sender", "type", "content_type", "header", "products", "parent", "parent_id", "children", "current_node",
    ]

    private static func structureIsWhole(in object: Any, isDeciding: Bool = false) -> Bool {
        if let list = object as? [Any] { return list.allSatisfy { structureIsWhole(in: $0, isDeciding: isDeciding) } }
        if let fields = object as? [String: Any] {
            return fields.allSatisfy { isWhole($0.key) && structureIsWhole(in: $0.value, isDeciding: decidingFields.contains($0.key)) }
        }
        return !isDeciding || (object as? String).map(isWhole) ?? true
    }
    private static func isWhole(_ text: String) -> Bool { !text.unicodeScalars.contains("\u{FFFD}") }

    /// The data with the two mistakes replaced, or nil when it has none of them.
    static func repaired(_ data: Data) -> Data? {
        // Only JSON is worth the time: a photo or a film starts with something else.
        let start = data.first { ![0x20, 0x09, 0x0A, 0x0D].contains($0) }
        guard data.count <= largestRepair, let start, "{[\"".utf8.contains(start) else { return nil }
        let (bytes, hasLoneHalf) = withoutLoneHalves([UInt8](data))
        guard !hasBlock(bytes) else { return nil }
        let text = String(decoding: bytes, as: UTF8.self)
        guard hasLoneHalf || !text.utf8.elementsEqual(bytes) else { return nil }
        return Data(text.utf8)
    }

    /// The same byte 32 times, and it is no ASCII. No letter is written like that,
    /// so a part of the file was overwritten, maybe with whole chats in it.
    private static func hasBlock(_ bytes: [UInt8]) -> Bool {
        var count = 0
        var last: UInt8 = 0
        for byte in bytes {
            count = byte == last && byte >= 0x80 ? count + 1 : 0
            if count == 31 { return true }
            last = byte
        }
        return false
    }

    /// Replaces every `\ud800`…`\udfff` that is not one half of a pair by `\ufffd`.
    private static func withoutLoneHalves(_ input: [UInt8]) -> ([UInt8], Bool) {
        var bytes = input
        var found = false
        var i = 0
        while i < bytes.count {
            guard bytes[i] == UInt8(ascii: "\\") else { i += 1; continue }
            guard let unit = escapedUnit(bytes, at: i) else { i += 2; continue }   // "\n", "\\", "\""
            if (0xD800...0xDBFF).contains(unit), let next = escapedUnit(bytes, at: i + 6), (0xDC00...0xDFFF).contains(next) {
                i += 12
                continue
            }
            if (0xD800...0xDFFF).contains(unit) {
                bytes.replaceSubrange(i..<i + 6, with: Array(#"\ufffd"#.utf8))
                found = true
            }
            i += 6
        }
        return (bytes, found)
    }

    /// The number in `\u1234` at `start`, or nil when something else stands there.
    private static func escapedUnit(_ bytes: [UInt8], at start: Int) -> UInt16? {
        guard start + 6 <= bytes.count, bytes[start] == UInt8(ascii: "\\"), bytes[start + 1] == UInt8(ascii: "u") else { return nil }
        var value: UInt16 = 0
        for byte in bytes[start + 2..<start + 6] {
            guard let digit = Character(UnicodeScalar(byte)).hexDigitValue else { return nil }
            value = value * 16 + UInt16(digit)
        }
        return value
    }
}

/// Dates from an export that can be real.
enum ChatDate {
    /// The date, or nil before 2000 and after 9999. Servers write "no date" as
    /// the year 1 or 1970, and then the first chat would be 2,000 years old.
    /// The same limits as in `ChatGPTExportParser`.
    static func real(_ date: Date?) -> Date? {
        guard let date, date.timeIntervalSince1970 >= ChatGPTExportParser.earliestSeconds,
              date.timeIntervalSince1970 < ChatGPTExportParser.tooLateSeconds else { return nil }
        return date
    }
}

/// Is one text a part of another? `String.contains` starts again at every
/// letter, so two long texts with the same line of dots needed minutes.
enum TextSearch {
    /// Compares the UTF-8 bytes and never goes back in `text` (Knuth, Morris
    /// and Pratt), so the time grows with the length of both texts.
    static func contains(_ part: String, in text: String) -> Bool {
        // "é" can be one character or "e" and an accent. For `String` both are the same.
        guard part.utf8.allSatisfy({ $0 < 0x80 }), text.utf8.allSatisfy({ $0 < 0x80 }) else {
            return containsBytes(part.precomposedStringWithCanonicalMapping, in: text.precomposedStringWithCanonicalMapping)
        }
        return containsBytes(part, in: text)
    }

    private static func containsBytes(_ part: String, in text: String) -> Bool {
        let part = Array(part.utf8)
        guard !part.isEmpty else { return true }
        guard part.count <= text.utf8.count else { return false }
        // How much of the start of `part` ends at each place of `part`.
        var starts = [Int32](repeating: 0, count: part.count)
        var length = 0
        for i in part.indices.dropFirst() {
            while length > 0, part[i] != part[length] { length = Int(starts[length - 1]) }
            if part[i] == part[length] { length += 1 }
            starts[i] = Int32(length)
        }
        var found = 0
        for byte in text.utf8 {
            while found > 0, byte != part[found] { found = Int(starts[found - 1]) }
            if byte == part[found] { found += 1 }
            if found == part.count { return true }
        }
        return false
    }
}
