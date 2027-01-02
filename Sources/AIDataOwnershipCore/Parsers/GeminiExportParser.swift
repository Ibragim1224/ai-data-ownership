import Foundation

/// Errors thrown when reading a Gemini (Google Takeout) export.
public enum GeminiExportError: Error, Equatable, Sendable, CustomStringConvertible {
    /// The data is not valid JSON (or the file is cut off).
    case invalidJSON
    /// Valid JSON, but not a list of My Activity records.
    case unsupportedShape
    /// The export is `MyActivity.html`. This version reads JSON only.
    case htmlExportNotSupported
    /// The file is a `.tgz` archive. This version reads ZIP only.
    case tgzNotSupported
    /// The ZIP has no Gemini My Activity JSON file.
    case noActivityFile

    public var description: String {
        switch self {
        case .invalidJSON:
            "The Gemini export is not valid JSON, or it is cut off."
        case .unsupportedShape:
            "This file does not look like a Gemini My Activity export."
        case .htmlExportNotSupported:
            "This Gemini export is in HTML. Please export it again as JSON: in Google Takeout, "
                + "under \"My Activity\", open \"Multiple formats\" and set \"Activity records\" to JSON."
        case .tgzNotSupported:
            "This export is a .tgz file. Please export it again and choose \"File type: .zip\" in Google Takeout."
        case .noActivityFile:
            "No Gemini My Activity JSON file was found in the ZIP."
        }
    }
}

/// The result of reading a Gemini export.
public struct GeminiExport: Sendable, Equatable {
    /// The chats, oldest first. Most of them are **inferred** (see
    /// `GeminiExportParser`), because the export has no conversation ids.
    public let conversations: [Conversation]
    /// Records that are not Gemini chats (other products, "Used ..." entries,
    /// non-object entries, records with no text at all).
    public let skippedRecordCount: Int
    /// Records dropped because the same `time` + `title` was already read
    /// (for example from another part of a multi-part export).
    public let duplicateRecordCount: Int
    /// How many of `conversations` were grouped by time (inferred) instead
    /// of by an id from a link (`titleUrl` or `details`). The report model has
    /// no field for this, so the app can read it here.
    public let inferredConversationCount: Int

    public init(conversations: [Conversation], skippedRecordCount: Int, duplicateRecordCount: Int, inferredConversationCount: Int) {
        self.conversations = conversations
        self.skippedRecordCount = skippedRecordCount
        self.duplicateRecordCount = duplicateRecordCount
        self.inferredConversationCount = inferredConversationCount
    }
}

/// Reads the Google Takeout "My Activity > Gemini Apps" export (`MyActivity.json`).
///
/// Google only documents the generic My Activity fields; the Gemini-specific
/// shape comes from third-party notes and is **not confirmed**. So the parser
/// is tolerant: unknown fields are ignored and missing fields are skipped.
///
/// The file is a top-level array of activity records:
/// `{ header, title, titleUrl, details[].url, time, products, safeHtmlItem[].html, attachedFiles, ... }`.
/// - Only records whose `products` (or `header`, without products) name Gemini
///   are chats. "Used ..." records without a reply are not chats either. Both
///   are counted in `skippedRecordCount`.
/// - Each record gives a user message (from `title`, with a leading
///   "Prompted " removed) and, if there is one, an assistant message (the
///   reply HTML from `safeHtmlItem`, turned into plain text, never rendered).
/// - Object-form variant: `{ "conversations": [ records ] }` is read the same way.
///
/// **Inferred conversations.** The export has no conversation id. Records are
/// grouped like this:
/// 1. If `titleUrl` clearly carries a chat id (`https://gemini.google.com/app/<id>`),
///    records with the same id form one chat. If it has none, the first entry
///    of `details` whose `url` has such an id is used.
/// 2. Otherwise records are sorted by time; a record joins the previous chat
///    when it is on the same day (UTC) and at most 30 minutes after it.
///    A new day or a longer gap starts a new chat. These chats get ids like
///    `gemini-inferred-3` and are counted in `inferredConversationCount`.
/// 3. Records without a valid time each become their own chat.
///
/// Memory: like `ChatGPTExportParser`, records are decoded one at a time
/// (`JSONArraySplitter`), from a memory-mapped file. Only the small extracted
/// text of each record is kept, because grouping needs all records.
/// No network calls and no logging.
public enum GeminiExportParser {

    /// Records that are this close together (and on the same day) are one chat.
    public static let conversationGap: TimeInterval = 30 * 60

    /// Parses one export file (`MyActivity.json`).
    public static func parse(data: Data) throws -> GeminiExport {
        var collector = RecordCollector()
        try collector.read(data)
        return collector.export()
    }

    /// Parses one export file. The file is memory-mapped, not copied into RAM.
    public static func parse(contentsOf url: URL) throws -> GeminiExport {
        try parse(data: Data(contentsOf: url, options: .alwaysMapped))
    }

    // MARK: - Records

    /// One chat record, already turned into plain text.
    struct Record: Sendable, Equatable {
        /// The raw `time` and `title` values, used to remove repeats.
        var rawTime: String
        var rawTitle: String
        var date: Date?
        var prompt: String
        var reply: String
        /// A chat id taken from `titleUrl` or `details`, when one clearly has it.
        var chatID: String?
    }

    /// Calls `body` for every chat record in `data`, in file order, and
    /// returns how many entries were skipped.
    ///
    /// Throws `.invalidJSON` for broken JSON and `.unsupportedShape` when the
    /// JSON is not a list of My Activity records.
    @discardableResult
    static func forEachRecord(in data: Data, onGemini: () -> Void = {}, _ body: (Record) throws -> Void) throws -> Int {
        let dates = DateParser()
        var skipped = 0
        var looksLikeActivity = false

        // Handles one decoded entry and updates the counters.
        func handle(_ element: Any) throws {
            guard let dict = element as? [String: Any] else { skipped += 1; return }
            if dict["header"] != nil || dict["products"] != nil { looksLikeActivity = true }
            if isGeminiRecord(dict) { onGemini() }
            if let record = record(from: dict, dates: dates) {
                try body(record)
            } else {
                skipped += 1
            }
        }

        let ranges: [Range<Data.Index>]
        do {
            ranges = try JSONArraySplitter.elementRanges(in: data)
        } catch JSONArraySplitter.SplitError.notAnArray {
            // Object-form variant: { "conversations": [ records ] }.
            guard let object = try? LenientJSON.object(with: data) else {
                throw GeminiExportError.invalidJSON
            }
            guard let list = (object as? [String: Any])?["conversations"] as? [Any] else {
                throw GeminiExportError.unsupportedShape
            }
            for element in list { try handle(element) }
            if !list.isEmpty && !looksLikeActivity { throw GeminiExportError.unsupportedShape }
            return skipped
        } catch {
            throw GeminiExportError.invalidJSON
        }

        for range in ranges {
            try withObjectPool {
                let element: Any
                do {
                    element = try LenientJSON.object(with: data[range])
                } catch {
                    throw GeminiExportError.invalidJSON
                }
                try handle(element)
            }
        }
        // A non-empty list where nothing looks like My Activity (for example
        // a ChatGPT file) is the wrong file, not an empty Gemini export.
        if !ranges.isEmpty && !looksLikeActivity { throw GeminiExportError.unsupportedShape }
        return skipped
    }

    /// Turns one activity record into a chat record, or nil when it is not a chat.
    static func record(from dict: [String: Any], dates: DateParser) -> Record? {
        guard isGeminiRecord(dict) else { return nil }

        let rawTitle = (dict["title"] as? String) ?? ""
        let prompt = promptText(fromTitle: rawTitle).trimmingCharacters(in: .whitespacesAndNewlines)
        let replies = ((dict["safeHtmlItem"] as? [Any]) ?? []).compactMap { item -> String? in
            guard let html = (item as? [String: Any])?["html"] as? String else { return nil }
            let text = plainText(fromHTML: html)
            return text.isEmpty ? nil : text
        }
        let reply = replies.joined(separator: "\n\n")

        // "Used ..." entries (a feature was used, nothing was typed) have no reply.
        if reply.isEmpty && (rawTitle.hasPrefix("Used ") || !rawTitle.hasPrefix(typedPrefix) && isOnlyUse(rawTitle, of: productNames(dict))) { return nil }
        // Nothing to scan at all.
        if prompt.isEmpty && reply.isEmpty { return nil }

        let rawTime = (dict["time"] as? String) ?? ""
        return Record(
            rawTime: rawTime,
            rawTitle: rawTitle,
            date: dates.date(rawTime),
            prompt: prompt,
            reply: reply,
            chatID: chatID(from: dict)
        )
    }

    /// True when `products` or `header` names Gemini. The heading is in the
    /// language of the account ("Gemini Apps", "Aplicaciones de Gemini",
    /// "Приложения Gemini"), and it was "Bard" before 2024.
    static func isGeminiRecord(_ dict: [String: Any]) -> Bool {
        // The English name is clear, also in the header of a record with odd products.
        ((dict["header"] as? String) ?? "").contains("Gemini Apps") || productNames(dict).contains { name in
            name.range(of: "gemini", options: .caseInsensitive) != nil || name.trimmingCharacters(in: .whitespaces).lowercased() == "bard"
        }
    }

    /// The header can be the name of an app on the phone: "Gemini" in the list of
    /// used apps has the product "Android". So any other name counts only without products.
    private static func productNames(_ dict: [String: Any]) -> [String] {
        let products = ((dict["products"] as? [Any]) ?? []).compactMap { $0 as? String }
        return products.isEmpty ? [(dict["header"] as? String) ?? ""] : products
    }

    /// "Gemini-Apps verwendet", "Se usó Aplicaciones de Gemini": "Used Gemini Apps"
    /// in other languages. The name of the product and at most two words.
    private static func isOnlyUse(_ title: String, of products: [String]) -> Bool {
        products.contains { name in
            guard !name.isEmpty, let range = title.range(of: name) else { return false }
            let words = title.replacingCharacters(in: range, with: " ").split { $0.isWhitespace || "\"'«»„“”".contains($0) }
            return words.count <= 2 && words.allSatisfy { $0.allSatisfy(\.isLetter) }
        }
    }

    /// Removes a leading "Prompted " (the English export's verb). Any other
    /// title, including other languages, is left as it is.
    static func promptText(fromTitle title: String) -> String {
        title.hasPrefix(typedPrefix) ? String(title.dropFirst(typedPrefix.count)) : title
    }
    private static let typedPrefix = "Prompted "

    /// The chat id of a record: from `titleUrl`, or else from the first entry
    /// of `details` whose `url` passes the same strict check. A missing or
    /// oddly shaped `details` is ignored.
    static func chatID(from dict: [String: Any]) -> String? {
        if let id = chatID(fromLink: dict["titleUrl"] as? String) { return id }
        for entry in (dict["details"] as? [Any]) ?? [] {
            if let id = chatID(fromLink: (entry as? [String: Any])?["url"] as? String) { return id }
        }
        return nil
    }

    /// The chat id in `https://gemini.google.com/app/<id>`, if the URL has
    /// exactly that form and the id is 8 to 64 letters or digits. Otherwise
    /// nil, so we never guess an id from an unknown link. Links are never opened.
    static func chatID(fromLink value: String?) -> String? {
        guard let value, value.count <= 300, let url = URL(string: value),
              url.scheme == "https", url.host == "gemini.google.com" else { return nil }
        let parts = url.path.split(separator: "/")
        guard parts.count == 2, parts[0] == "app" else { return nil }
        let id = parts[1]
        guard (8...64).contains(id.count), id.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else { return nil }
        return String(id)
    }

    // MARK: - Grouping

    /// Collects records from one or more files, removes repeats and groups
    /// them into chats (rules in the type comment).
    struct RecordCollector {
        private(set) var records: [Record] = []
        private(set) var skipped = 0
        private(set) var duplicates = 0
        private var seen = Set<String>()

        /// Reads one file. On error nothing from that file is kept.
        /// Returns true when the file has records of Gemini.
        @discardableResult
        mutating func read(_ data: Data) throws -> Bool {
            var fileRecords: [Record] = []
            var isGemini = false
            let fileSkipped = try forEachRecord(in: data, onGemini: { isGemini = true }) { fileRecords.append($0) }
            skipped += fileSkipped
            for record in fileRecords { add(record) }
            return isGemini
        }

        mutating func add(_ record: Record) {
            // Same time + same title = the same record (multi-part exports).
            let key = record.rawTime + "\u{0}" + record.rawTitle
            guard seen.insert(key).inserted else { duplicates += 1; return }
            records.append(record)
        }

        func export() -> GeminiExport {
            let (conversations, inferred) = GeminiExportParser.group(records)
            return GeminiExport(conversations: conversations, skippedRecordCount: skipped,
                                duplicateRecordCount: duplicates, inferredConversationCount: inferred)
        }
    }

    /// Groups records into chats. Returns the chats (oldest first) and how
    /// many of them were inferred from times.
    static func group(_ records: [Record]) -> ([Conversation], Int) {
        let calendar = ScanReport.utcCalendar
        let sorted = oldestFirst(records, date: \.date)

        var groups: [(id: String, records: [Record])] = []
        var groupIndexByChatID: [String: Int] = [:]
        var lastInferredIndex: Int?
        var inferredCount = 0

        for record in sorted {
            // 1. A clear chat id from a link.
            if let chatID = record.chatID {
                if let index = groupIndexByChatID[chatID] {
                    groups[index].records.append(record)
                } else {
                    groupIndexByChatID[chatID] = groups.count
                    groups.append((id: "gemini-\(chatID)", records: [record]))
                }
                continue
            }
            // 2. Same day and a short gap: the same (inferred) chat.
            if let index = lastInferredIndex, let date = record.date,
               let previous = groups[index].records.last?.date,
               calendar.isDate(previous, inSameDayAs: date),
               date.timeIntervalSince(previous) <= conversationGap {
                groups[index].records.append(record)
                continue
            }
            // 3. Otherwise a new inferred chat (always for records without a time).
            inferredCount += 1
            lastInferredIndex = record.date == nil ? nil : groups.count
            groups.append((id: "gemini-inferred-\(inferredCount)", records: [record]))
        }

        let conversations = groups.map { group -> Conversation in
            var messages: [Message] = []
            for (n, record) in group.records.enumerated() {
                if !record.prompt.isEmpty {
                    messages.append(Message(id: "\(group.id)-\(n)-prompt", role: .user, text: record.prompt, createdAt: record.date))
                }
                if !record.reply.isEmpty {
                    messages.append(Message(id: "\(group.id)-\(n)-reply", role: .assistant, text: record.reply, createdAt: record.date))
                }
            }
            let dates = group.records.compactMap(\.date)
            return Conversation(id: group.id, title: title(for: group.records),
                                createdAt: dates.min(), updatedAt: dates.max(), messages: messages)
        }
        return (oldestFirst(conversations, date: \.createdAt), inferredCount)
    }

    /// Stable sort by date, oldest first; items without a date go last in
    /// their original order.
    private static func oldestFirst<T>(_ items: [T], date: (T) -> Date?) -> [T] {
        items.enumerated().sorted { a, b in
            switch (date(a.element), date(b.element)) {
            case let (x?, y?): return x != y ? x < y : a.offset < b.offset
            case (_?, nil): return true
            case (nil, _?): return false
            case (nil, nil): return a.offset < b.offset
            }
        }.map(\.element)
    }

    /// The export has no chat titles, so we use the first line of the first
    /// prompt, cut to 80 characters. The report masks titles anyway, also most
    /// values that are cut here (see `KnownValueDetector.cutValue`).
    static func title(for records: [Record]) -> String {
        guard let prompt = records.first(where: { !$0.prompt.isEmpty })?.prompt else { return "Gemini chat" }
        let firstLine = prompt.split(whereSeparator: \.isNewline).first.map(String.init) ?? prompt
        return firstLine.count > 80 ? String(firstLine.prefix(80)) + "…" : firstLine
    }

    // MARK: - HTML to plain text

    /// Turns reply HTML into plain text: tags are removed (line-break tags
    /// become new lines, `<script>`/`<style>` content is dropped) and
    /// entities like `&amp;` or `&#39;` are decoded. Plain code only: the
    /// HTML is never rendered and no web view is used.
    static func plainText(fromHTML html: String) -> String {
        let chars = Array(html.unicodeScalars)
        var out = String.UnicodeScalarView()
        var i = 0

        while i < chars.count {
            let c = chars[i]
            if c == "<" {
                guard let close = firstIndex(of: ">", in: chars, from: i + 1) else {
                    // No more ">" anywhere: the rest is plain text.
                    out.append(contentsOf: chars[i...])
                    break
                }
                let name = tagName(chars[(i + 1)..<close])
                i = close + 1
                if name == "script" || name == "style" {
                    i = endOfElement(name, in: chars, from: i) // drop the content
                } else if lineBreakTags.contains(name) {
                    out.append("\n")
                } else if name == "/td" || name == "/th" {
                    out.append(" ")   // "Password" and its value in the next cell stay two words
                }
            } else if c == "&", let (decoded, next) = decodeEntity(chars, at: i) {
                out.append(contentsOf: decoded.unicodeScalars)
                i = next
            } else {
                out.append(c)
                i += 1
            }
        }
        return tidy(String(out))
    }

    /// Tags that start a new line (opening or closing).
    private static let lineBreakTags: Set<String> = ["br", "p", "/p", "div", "/div", "li", "/li", "tr", "/tr",
                                                     "/h1", "/h2", "/h3", "/h4", "/h5", "/h6", "/pre", "/blockquote"]

    /// "p" for `<p class=x>`, "/p" for `</p>`, "br" for `<br/>`. Lowercased.
    private static func tagName(_ inside: ArraySlice<Unicode.Scalar>) -> String {
        var name = String.UnicodeScalarView()
        for c in inside {
            if c == "/" && name.isEmpty { name.append(c); continue }
            guard c.isASCII, c.properties.isAlphabetic || ("0"..."9").contains(c) else { break }
            name.append(c)
            if name.count > 12 { break } // real tag names are short
        }
        return String(name).lowercased()
    }

    private static func firstIndex(of target: Unicode.Scalar, in chars: [Unicode.Scalar], from start: Int) -> Int? {
        var j = start
        while j < chars.count {
            if chars[j] == target { return j }
            j += 1
        }
        return nil
    }

    /// Index just after `</name>`, or the end of the text if it is never closed.
    private static func endOfElement(_ name: String, in chars: [Unicode.Scalar], from start: Int) -> Int {
        var j = start
        var close = -1
        while let open = firstIndex(of: "<", in: chars, from: j) {
            // The first ">" after this "<". If the last one we found is still
            // ahead, it is the same one: reuse it, so "<<<<...>" stays linear.
            if close <= open {
                guard let next = firstIndex(of: ">", in: chars, from: open + 1) else { return chars.count }
                close = next
            }
            if tagName(chars[(open + 1)..<close]) == "/" + name { return close + 1 }
            j = open + 1
        }
        return chars.count
    }

    private static let namedEntities: [String: String] = [
        "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " ",
        "ldquo": "“", "rdquo": "”", "lsquo": "‘", "rsquo": "’", "laquo": "«", "raquo": "»", "ndash": "–", "mdash": "—", "hellip": "…", "bull": "•",
    ]

    /// Decodes `&name;`, `&#123;` or `&#x1F600;` at `start`. Returns the text
    /// and the index after the `;`, or nil (then the `&` stays as text).
    private static func decodeEntity(_ chars: [Unicode.Scalar], at start: Int) -> (String, Int)? {
        // Entities are short: look at most 10 characters ahead for ";".
        var end = start + 1
        while end < chars.count, end - start <= 10, chars[end] != ";" { end += 1 }
        guard end < chars.count, chars[end] == ";", end > start + 1 else { return nil }
        var body = String.UnicodeScalarView()
        body.append(contentsOf: chars[(start + 1)..<end])
        let name = String(body)

        if name.hasPrefix("#") {
            let digits = name.dropFirst()
            let value: UInt32?
            if digits.hasPrefix("x") || digits.hasPrefix("X") {
                value = UInt32(digits.dropFirst(), radix: 16)
            } else {
                value = UInt32(digits, radix: 10)
            }
            guard let value, value != 0, let scalar = Unicode.Scalar(value) else { return nil }
            return (String(Character(scalar)), end + 1)
        }
        guard let text = namedEntities[name.lowercased()] else { return nil }
        return (text, end + 1)
    }

    /// Trims spaces at the ends of lines and of the text, and keeps at most
    /// one empty line in a row.
    private static func tidy(_ text: String) -> String {
        var lines: [String] = []
        var blankRun = 0
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            blankRun = trimmed.isEmpty ? blankRun + 1 : 0
            if blankRun > 1 { continue }
            lines.append(trimmed)
        }
        return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Helpers

    /// Parses ISO 8601 times like `2026-01-05T14:03:22.123Z` (the fraction
    /// is optional). A missing or bad value gives nil. One parser per file,
    /// because creating date formatters is slow.
    final class DateParser {
        private let withFraction: ISO8601DateFormatter
        private let plain: ISO8601DateFormatter

        init() {
            withFraction = ISO8601DateFormatter()
            withFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            plain = ISO8601DateFormatter()
            plain.formatOptions = [.withInternetDateTime]
        }

        func date(_ value: String) -> Date? {
            guard !value.isEmpty, value.count <= 40 else { return nil }
            return ChatDate.real(withFraction.date(from: value) ?? plain.date(from: value))
        }
    }

    /// Drains an autorelease pool per record on Apple platforms (see
    /// `ChatGPTExportParser`). Linux has no autorelease pools.
    private static func withObjectPool<T>(_ work: () throws -> T) throws -> T {
        #if canImport(ObjectiveC)
        return try autoreleasepool(invoking: work)
        #else
        return try work()
        #endif
    }
}
