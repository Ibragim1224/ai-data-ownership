import Foundation

/// Finds where each element of a top-level JSON array starts and ends,
/// **without** decoding it.
///
/// This lets the parser decode one conversation at a time instead of the
/// whole file at once. It only tracks strings (so brackets inside text are
/// ignored) and bracket depth. Each element is still fully checked later by
/// `JSONSerialization`, so broken JSON inside an element is caught there.
///
/// `memberRanges(in:)` does the same for one JSON object (`{"key": value}`):
/// the Claude parser uses it to read a big conversation one message at a time.
enum JSONArraySplitter {

    enum SplitError: Error {
        /// The data does not start with `[`.
        case notAnArray
        /// The data does not start with `{` (only for `memberRanges`).
        case notAnObject
        /// The array structure is broken (truncated, missing comma, extra text, ...).
        case malformed
    }

    // ASCII codes we care about.
    private static let openBracket = UInt8(ascii: "["), closeBracket = UInt8(ascii: "]")
    private static let openBrace = UInt8(ascii: "{"), closeBrace = UInt8(ascii: "}")
    private static let quote = UInt8(ascii: "\""), backslash = UInt8(ascii: "\\")
    private static let comma = UInt8(ascii: ","), colon = UInt8(ascii: ":")

    /// Returns the byte range of each array element, as indices into `data`.
    static func elementRanges(in data: Data) throws -> [Range<Data.Index>] {
        let offsets = try data.withUnsafeBytes { try elementOffsets(in: $0) }
        let base = data.startIndex
        return offsets.map { (base + $0.lowerBound)..<(base + $0.upperBound) }
    }

    private static func elementOffsets(in bytes: UnsafeRawBufferPointer) throws -> [Range<Int>] {
        let n = bytes.count
        var i = 0

        // Skip a UTF-8 byte order mark if there is one.
        if n >= 3, bytes[0] == 0xEF, bytes[1] == 0xBB, bytes[2] == 0xBF { i = 3 }

        i = skipWhitespace(bytes, from: i)
        guard i < n, bytes[i] == openBracket else { throw SplitError.notAnArray }
        i = skipWhitespace(bytes, from: i + 1)

        var ranges: [Range<Int>] = []
        if i < n, bytes[i] == closeBracket {
            i += 1 // empty array
        } else {
            while true {
                let end = try skipValue(bytes, from: i)
                ranges.append(i..<end)
                i = skipWhitespace(bytes, from: end)
                guard i < n else { throw SplitError.malformed } // file ended early
                if bytes[i] == comma {
                    i = skipWhitespace(bytes, from: i + 1)
                } else if bytes[i] == closeBracket {
                    i += 1
                    break
                } else {
                    throw SplitError.malformed
                }
            }
        }

        // Only whitespace may follow the closing bracket.
        guard skipWhitespace(bytes, from: i) == n else { throw SplitError.malformed }
        return ranges
    }

    /// Returns the byte ranges of each `"key": value` pair of a top-level JSON
    /// object, as indices into `data`. The key range includes its quotes.
    /// Values are not checked here; decode them with `JSONSerialization`.
    static func memberRanges(in data: Data) throws -> [(key: Range<Data.Index>, value: Range<Data.Index>)] {
        let offsets = try data.withUnsafeBytes { try memberOffsets(in: $0) }
        let base = data.startIndex
        return offsets.map { member in
            ((base + member.key.lowerBound)..<(base + member.key.upperBound),
             (base + member.value.lowerBound)..<(base + member.value.upperBound))
        }
    }

    private static func memberOffsets(in bytes: UnsafeRawBufferPointer) throws -> [(key: Range<Int>, value: Range<Int>)] {
        let n = bytes.count
        var i = 0
        if n >= 3, bytes[0] == 0xEF, bytes[1] == 0xBB, bytes[2] == 0xBF { i = 3 }

        i = skipWhitespace(bytes, from: i)
        guard i < n, bytes[i] == openBrace else { throw SplitError.notAnObject }
        i = skipWhitespace(bytes, from: i + 1)

        var members: [(key: Range<Int>, value: Range<Int>)] = []
        if i < n, bytes[i] == closeBrace {
            i += 1 // empty object
        } else {
            while true {
                // "key"
                guard i < n, bytes[i] == quote else { throw SplitError.malformed }
                let keyEnd = try skipString(bytes, from: i)
                let key = i..<keyEnd
                // :
                i = skipWhitespace(bytes, from: keyEnd)
                guard i < n, bytes[i] == colon else { throw SplitError.malformed }
                // value
                i = skipWhitespace(bytes, from: i + 1)
                let valueEnd = try skipValue(bytes, from: i)
                members.append((key, i..<valueEnd))
                // , or }
                i = skipWhitespace(bytes, from: valueEnd)
                guard i < n else { throw SplitError.malformed } // object ended early
                if bytes[i] == comma {
                    i = skipWhitespace(bytes, from: i + 1)
                } else if bytes[i] == closeBrace {
                    i += 1
                    break
                } else {
                    throw SplitError.malformed
                }
            }
        }

        guard skipWhitespace(bytes, from: i) == n else { throw SplitError.malformed }
        return members
    }

    /// Returns the index just after the JSON value that starts at `start`.
    private static func skipValue(_ bytes: UnsafeRawBufferPointer, from start: Int) throws -> Int {
        let n = bytes.count
        guard start < n else { throw SplitError.malformed }

        switch bytes[start] {
        case quote:
            return try skipString(bytes, from: start)

        case openBrace, openBracket:
            // Object or array: walk until the bracket depth is back to zero.
            var depth = 0
            var j = start
            while j < n {
                switch bytes[j] {
                case quote:
                    j = try skipString(bytes, from: j)
                    continue
                case openBrace, openBracket:
                    depth += 1
                case closeBrace, closeBracket:
                    depth -= 1
                    if depth == 0 { return j + 1 }
                default:
                    break
                }
                j += 1
            }
            throw SplitError.malformed // never closed

        default:
            // Number, true, false, or null: runs until a separator.
            var j = start
            while j < n, !isSeparator(bytes[j]) { j += 1 }
            guard j > start else { throw SplitError.malformed } // e.g. "[1,]"
            return j
        }
    }

    /// `start` points at an opening quote. Returns the index after the closing quote.
    private static func skipString(_ bytes: UnsafeRawBufferPointer, from start: Int) throws -> Int {
        var j = start + 1
        while j < bytes.count {
            if bytes[j] == backslash {
                j += 2 // skip the escaped character, e.g. \" or \\
                continue
            }
            if bytes[j] == quote { return j + 1 }
            j += 1
        }
        throw SplitError.malformed // string never closed
    }

    private static func skipWhitespace(_ bytes: UnsafeRawBufferPointer, from start: Int) -> Int {
        var j = start
        while j < bytes.count, isWhitespace(bytes[j]) { j += 1 }
        return j
    }

    private static func isWhitespace(_ byte: UInt8) -> Bool {
        byte == 0x20 || byte == 0x0A || byte == 0x0D || byte == 0x09
    }

    private static func isSeparator(_ byte: UInt8) -> Bool {
        isWhitespace(byte) || byte == comma || byte == closeBracket || byte == closeBrace
    }
}
