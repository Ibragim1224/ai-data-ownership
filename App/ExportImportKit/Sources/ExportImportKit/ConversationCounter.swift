import Foundation

/// Counts the entries of a top-level JSON array **without decoding them**,
/// so the scan can show a percentage.
///
/// One quick pass over the (memory-mapped) bytes: it tracks strings (so
/// brackets and commas inside text don't count) and bracket depth. It is
/// only used for the progress bar; the real parsing and all checks stay in
/// the core parser. If the file is broken, the count may be off, and the
/// parser reports the error as before.
enum ConversationCounter {

    /// Number of entries in the top-level array of the file, or 0 if it
    /// can't be read or isn't an array.
    static func count(contentsOf url: URL) -> Int {
        guard let data = try? Data(contentsOf: url, options: .alwaysMapped) else { return 0 }
        return count(in: data)
    }

    static func count(in data: Data) -> Int {
        data.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) -> Int in
            let quote = UInt8(ascii: "\""), backslash = UInt8(ascii: "\\")
            let openBracket = UInt8(ascii: "["), closeBracket = UInt8(ascii: "]")
            let openBrace = UInt8(ascii: "{"), closeBrace = UInt8(ascii: "}")
            let comma = UInt8(ascii: ",")

            var depth = 0
            var inString = false
            var escaped = false
            var sawElementAtTop = false   // something since the last top-level comma
            var count = 0

            // Must start with "[" (after spaces); otherwise it isn't a list.
            guard let first = bytes.first(where: { ![0x20, 0x0A, 0x0D, 0x09].contains($0) }),
                  first == openBracket else { return 0 }

            for byte in bytes {
                if inString {
                    if escaped { escaped = false }
                    else if byte == backslash { escaped = true }
                    else if byte == quote { inString = false }
                    continue
                }
                switch byte {
                case quote:
                    inString = true
                    if depth == 1 { sawElementAtTop = true }
                case openBracket, openBrace:
                    if depth == 1 { sawElementAtTop = true }
                    depth += 1
                case closeBracket, closeBrace:
                    depth -= 1
                    if depth == 0 {
                        // End of the top-level array.
                        if sawElementAtTop { count += 1 }
                        return count
                    }
                case comma where depth == 1:
                    if sawElementAtTop { count += 1 }
                    sawElementAtTop = false
                case 0x20, 0x0A, 0x0D, 0x09:
                    break
                default:
                    // Numbers, true/false/null at the top level.
                    if depth == 1 { sawElementAtTop = true }
                }
            }
            return count   // truncated file: best effort
        }
    }
}
