import Foundation

/// Everything the dashboard and the recap need, worked out from a scan.
///
/// - `Codable`, so the app can cache it on the device.
/// - Holds **no message text and no full sensitive values**: only counts,
///   dates, chat titles, kinds, and masked values (like `***-**-6789`).
///   Chat titles are masked too (`"my SSN ***-**-6789"`), because a title
///   can contain the same private data as a message.
/// - Months are text keys like `"2026-01"` so the cache doesn't depend on
///   time zones when it's read back.
public struct ScanReport: Codable, Sendable, Equatable {

    /// Bump this when the format changes, so old caches can be thrown away.
    /// 2: chat titles are masked (version 1 caches may hold full titles).
    /// 3: adds `groups` (the same value found in several places = one group).
    /// 4: adds email findings (yellow); older caches have none, so re-scan.
    /// 5: adds phone number findings (yellow); older caches have none, so re-scan.
    /// 6: adds findings from earlier versions of edited messages (`fromEarlierVersion`).
    /// 7: adds `unreadPhotoCount` and `unreadFileCount`.
    public static let currentSchemaVersion = 7
    public let schemaVersion: Int

    /// Where the data came from, e.g. "chatgpt". Lets us compare Claude or
    /// Gemini exports later. Optional.
    public let source: String?

    // MARK: Totals
    // Messages and dates count the visible threads only, not earlier versions.

    public let conversationCount: Int
    /// All messages in the visible threads (user, assistant, system, tool).
    public let messageCount: Int
    public let userMessageCount: Int
    /// Messages the detectors looked at (user messages, plus assistant
    /// messages if that option was on).
    public let scannedMessageCount: Int
    public let firstMessageDate: Date?
    public let lastMessageDate: Date?

    /// Photos and other files the user uploaded. The scan reads text only, so
    /// these were not checked. Each upload counts once, also when it is listed
    /// in several messages or chats. 0 means none; `nil` means not counted
    /// (the reader for this service doesn't look for uploads).
    public let unreadPhotoCount: Int?
    public let unreadFileCount: Int?

    public let findingCount: Int
    /// One entry per severity (safe, caution, danger), always all three.
    public let findingsBySeverity: [SeverityCount]
    /// Only kinds that were found, most first.
    public let findingsByKind: [KindCount]

    // MARK: Timeline

    /// Every month from the first to the last message or finding, with no
    /// gaps. A month can have findings and 0 messages: findings from earlier
    /// versions count here, the earlier versions themselves don't.
    public let months: [MonthStats]
    /// The month with the most findings that need attention (yellow or red).
    /// `nil` when there are none. On a tie, the earlier month wins.
    public let mostPrivateMonth: String?

    // MARK: Lists

    /// Up to 5 chats with the most red findings, most first.
    public let topRedConversations: [ConversationCount]
    /// Every finding, in chat and message order, with masked values only.
    /// In each chat, findings from earlier versions come last.
    public let findings: [ReportFinding]
    /// The findings grouped by **unique value**: the same password pasted
    /// into 4 chats is one group ("found in 4 chats"); two different
    /// passwords are two groups, even though both are shown as `********`.
    /// In the order each value was first found. Holds no value or fingerprint.
    public let groups: [FindingGroup]

    // MARK: Score

    /// 0 (worst) to 100 (best), or `nil` when nothing was scanned (the UI
    /// shows "No data"). See `ScanReport.privacyScore(...)` for the formula.
    public let privacyScore: Int?
    /// Good / Some risks / Needs attention, from `privacyScore`. `nil` when
    /// there is no score.
    public let privacyBand: PrivacyBand?

    // MARK: - Small types

    /// A simple label for the score.
    public enum PrivacyBand: String, Codable, Sendable, Equatable {
        /// 80–100
        case good
        /// 60–79
        case someRisks
        /// 0–59 (always the case when any red finding exists)
        case needsAttention

        public init(score: Int) {
            switch score {
            case 80...: self = .good
            case 60..<80: self = .someRisks
            default: self = .needsAttention
            }
        }

        public var displayName: String {
            switch self {
            case .good: "Good"
            case .someRisks: "Some risks"
            case .needsAttention: "Needs attention"
            }
        }
    }

    public struct SeverityCount: Codable, Sendable, Equatable {
        public let severity: Severity
        public let count: Int
    }

    public struct KindCount: Codable, Sendable, Equatable {
        public let kind: FindingKind
        public let count: Int
    }

    public struct MonthStats: Codable, Sendable, Equatable {
        /// "yyyy-MM", e.g. "2026-01".
        public let month: String
        public let messages: Int
        public let userMessages: Int
        public let safeFindings: Int
        public let cautionFindings: Int
        public let dangerFindings: Int
        /// Yellow + red findings.
        public var attentionFindings: Int { cautionFindings + dangerFindings }
    }

    public struct ConversationCount: Codable, Sendable, Equatable {
        public let conversationId: String
        public let title: String
        public let count: Int
    }

    public struct ReportFinding: Codable, Sendable, Equatable {
        public let conversationId: String
        public let conversationTitle: String
        public let messageId: String
        public let messageDate: Date?
        public let role: Role
        public let kind: FindingKind
        public let severity: Severity
        /// Already masked by the Scanner. Never the full value.
        public let maskedValue: String
        /// True when the value was found only in an earlier version of the
        /// chat (e.g. before an edit), not in the messages the chat shows now.
        public internal(set) var fromEarlierVersion = false
    }

    /// One unique sensitive value and everywhere it was found.
    public struct FindingGroup: Codable, Sendable, Equatable {
        public let kind: FindingKind
        /// The worst severity among the group's findings.
        public let severity: Severity
        /// Masked, e.g. `********` or `***-**-6789`. Never the full value.
        public let maskedValue: String
        /// Chats this value was found in, each once, in the order found.
        public let conversationIds: [String]
        /// Positions of this group's findings in `ScanReport.findings`,
        /// so the app can list every place it was found.
        public let findingIndices: [Int]

        /// "Found in N chats".
        public var conversationCount: Int { conversationIds.count }
        /// How many times the value was found in total.
        public var findingCount: Int { findingIndices.count }
    }
}

// MARK: - Building a report

extension ScanReport {

    /// Builds the report from parsed chats and the Scanner's findings.
    ///
    /// - Parameters:
    ///   - includesAssistantMessages: whether the Scanner also scanned
    ///     assistant messages (only changes `scannedMessageCount`).
    ///   - calendar: used to group dates into months. Defaults to UTC so the
    ///     same export always gives the same months; the app can pass
    ///     `.current` to use the phone's time zone.
    ///   - topLimit: how many chats go in `topRedConversations`.
    ///   - titleDetectors: extra detectors used to mask chat titles.
    ///     Titles are **always** masked: `Masker.titleBaselineDetectors`
    ///     (every default detector; SSNs without a context word) run on top of
    ///     this list, so an empty list can't turn masking off.
    ///     Values from `findings` are masked in every title too. For that,
    ///     the messages that have a finding must still hold their text.
    public init(
        conversations: [Conversation],
        findings: [Finding],
        source: String? = nil,
        includesAssistantMessages: Bool = false,
        calendar: Calendar = ScanReport.utcCalendar,
        topLimit: Int = 5,
        titleDetectors: [any Detector] = AIDataOwnershipCore.defaultDetectors
    ) {
        schemaVersion = Self.currentSchemaVersion
        self.source = source

        let allMessages = conversations.flatMap(\.messages)
        conversationCount = conversations.count
        messageCount = allMessages.count
        userMessageCount = allMessages.filter { $0.role == .user }.count
        scannedMessageCount = conversations.reduce(0) { sum, chat in
            sum + chat.messages.filter(chat.isScanned(includingAssistant: includesAssistantMessages)).count
        }
        let messageDates = allMessages.compactMap(\.createdAt)
        firstMessageDate = messageDates.min()
        lastMessageDate = messageDates.max()

        let unread = Self.countUploads(in: conversations)
        unreadPhotoCount = unread?.photos
        unreadFileCount = unread?.files

        // Look up each finding's chat title and message date.
        // Titles are masked once here, so no full value ever reaches the report.
        // A title can hold a found value without a context word ("River#22 login").
        let foundValues = KnownValueDetector(
            Self.values(of: findings, in: conversations), allowsJoinedDigits: true)
        var titles: [String: String] = [:]
        var dates: [String: [String: Date]] = [:]   // conversation id -> message id -> date
        var earlierDates: [String: [String: Date]] = [:]   // the same for earlier versions
        for conversation in conversations {
            titles[conversation.id] = Masker.maskTitle(conversation.title, detectors: titleDetectors, knownValues: foundValues)
            for message in conversation.messages {
                if let date = message.createdAt { dates[conversation.id, default: [:]][message.id] = date }
            }
            for message in conversation.earlierMessages {
                if let date = message.createdAt { earlierDates[conversation.id, default: [:]][message.id] = date }
            }
        }
        let reportFindings = findings.map { finding in
            let messageDates = finding.fromEarlierVersion ? earlierDates : dates
            return ReportFinding(
                conversationId: finding.conversationId,
                conversationTitle: titles[finding.conversationId] ?? "",
                messageId: finding.messageId,
                messageDate: messageDates[finding.conversationId]?[finding.messageId],
                role: finding.role,
                kind: finding.kind,
                severity: finding.severity,
                maskedValue: finding.maskedValue,
                fromEarlierVersion: finding.fromEarlierVersion
            )
        }
        self.findings = reportFindings
        findingCount = reportFindings.count
        let findingGroups = Self.buildGroups(findings: findings, reportFindings: reportFindings)
        groups = findingGroups

        findingsBySeverity = Severity.allCases.map { severity in
            SeverityCount(severity: severity, count: reportFindings.filter { $0.severity == severity }.count)
        }
        findingsByKind = Dictionary(grouping: reportFindings, by: \.kind)
            .map { KindCount(kind: $0.key, count: $0.value.count) }
            .sorted { $0.count != $1.count ? $0.count > $1.count : $0.kind.rawValue < $1.kind.rawValue }

        // Timeline.
        let monthsList = Self.buildMonths(messages: allMessages, findings: reportFindings, calendar: calendar)
        months = monthsList
        mostPrivateMonth = monthsList
            .filter { $0.attentionFindings > 0 }
            .reduce(nil as MonthStats?) { best, month in
                // Strictly more wins, so on a tie the earlier month stays.
                guard let best else { return month }
                return month.attentionFindings > best.attentionFindings ? month : best
            }?.month

        // Top chats by red findings.
        topRedConversations = Dictionary(grouping: reportFindings.filter { $0.severity == .danger }, by: \.conversationId)
            .map { ConversationCount(conversationId: $0.key, title: titles[$0.key] ?? "", count: $0.value.count) }
            .sorted { $0.count != $1.count ? $0.count > $1.count : $0.conversationId < $1.conversationId }
            .prefix(topLimit)
            .map { $0 }

        // If only earlier versions were scanned and something was found there,
        // there is data: a missing score would show "No data" and hide it.
        let foundInEarlierVersion = findings.contains(where: \.fromEarlierVersion)
        let score = Self.privacyScore(
            conversationCount: conversations.count,
            scannedMessageCount: foundInEarlierVersion ? max(scannedMessageCount, 1) : scannedMessageCount,
            groups: findingGroups
        )
        privacyScore = score
        privacyBand = score.map(PrivacyBand.init(score:))
    }

    /// A Gregorian calendar in UTC.
    public static var utcCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    /// Counts the uploads of all chats, each id once. `nil` when no chat has
    /// an uploads list. If one id is listed as a photo and as a file (for
    /// example without a `mime_type`), it is one photo.
    private static func countUploads(in conversations: [Conversation]) -> (photos: Int, files: Int)? {
        let lists = conversations.compactMap(\.uploads)
        guard !lists.isEmpty else { return nil }

        var photoIDs = Set<String>()
        var fileIDs = Set<String>()
        // Uploads without an id can't be matched, so each one counts.
        var photosWithoutID = 0
        var filesWithoutID = 0
        for upload in lists.joined() {
            switch (upload.kind, upload.id) {
            case (.photo, let id?): photoIDs.insert(id)
            case (.file, let id?): fileIDs.insert(id)
            case (.photo, nil): photosWithoutID += 1
            case (.file, nil): filesWithoutID += 1
            }
        }
        return (photoIDs.count + photosWithoutID, fileIDs.subtracting(photoIDs).count + filesWithoutID)
    }

    /// The full values of the findings, read from the messages again (a
    /// `Finding` holds only the position). Used to mask titles, then dropped.
    private static func values(of findings: [Finding], in conversations: [Conversation]) -> [KnownValue] {
        struct Place: Hashable {
            let conversationId: String
            let messageId: String
            let isEarlier: Bool
        }
        func place(of finding: Finding) -> Place {
            Place(conversationId: finding.conversationId, messageId: finding.messageId, isEarlier: finding.fromEarlierVersion)
        }

        let places = Set(findings.map(place))
        var texts: [Place: [String]] = [:]
        for conversation in conversations {
            for (messages, isEarlier) in [(conversation.messages, false), (conversation.earlierMessages, true)] {
                for message in messages {
                    let key = Place(conversationId: conversation.id, messageId: message.id, isEarlier: isEarlier)
                    if places.contains(key) { texts[key, default: []].append(message.text) }
                }
            }
        }
        return findings.flatMap { finding -> [KnownValue] in
            // In a damaged export two messages can have the same id, and the
            // caller may have removed the text. So the position is used only
            // where it fits, and the value must have the right fingerprint.
            // A position from one text is only safe in another if both are UTF-8.
            // And there it can be in the middle of an emoji: reading a value that
            // starts or ends inside a character would stop the app.
            let possible = texts[place(of: finding)] ?? []
            guard possible.count == 1 || possible.allSatisfy(\.isContiguousUTF8) else { return [] }
            func isBetweenCharacters(_ index: String.Index, of text: String) -> Bool {
                index == text.endIndex || text.utf8[index] & 0xC0 != 0x80   // not inside a character of 2 to 4 bytes
            }
            for text in possible where finding.range.upperBound <= text.endIndex {
                guard isBetweenCharacters(finding.range.lowerBound, of: text), isBetweenCharacters(finding.range.upperBound, of: text) else { continue }
                if ValueFingerprint(String(text[finding.range]), kind: finding.kind) == finding.valueFingerprint {
                    let values = KnownValue.values(kind: finding.kind, range: finding.range, in: text)
                    return values + (values.first?.keysInside ?? [])
                }
            }
            return []
        }
    }

    /// What makes two findings "the same value".
    private enum GroupKey: Hashable {
        /// Normal case: findings from the `Scanner` carry a fingerprint.
        case fingerprint(FindingKind, ValueFingerprint)
        /// Findings made by hand (tests, previews) have none: fall back to
        /// kind + masked value, like before.
        case masked(FindingKind, String)
    }

    /// Groups findings by kind + value fingerprint. `findings` and
    /// `reportFindings` are the same list (same order), before and after
    /// adding titles and dates.
    private static func buildGroups(findings: [Finding], reportFindings: [ReportFinding]) -> [FindingGroup] {
        var order: [GroupKey] = []
        var indices: [GroupKey: [Int]] = [:]
        for (index, finding) in findings.enumerated() {
            let key: GroupKey = finding.valueFingerprint.map { .fingerprint(finding.kind, $0) }
                ?? .masked(finding.kind, finding.maskedValue)
            if indices[key] == nil { order.append(key) }
            indices[key, default: []].append(index)
        }
        return order.map { key in
            let members = indices[key]!.map { (index: $0, finding: reportFindings[$0]) }
            var chats: [String] = []
            for member in members where !chats.contains(member.finding.conversationId) {
                chats.append(member.finding.conversationId)
            }
            return FindingGroup(
                kind: members[0].finding.kind,
                severity: members.map(\.finding.severity).max() ?? .safe,
                maskedValue: members[0].finding.maskedValue,
                conversationIds: chats,
                findingIndices: members.map(\.index)
            )
        }
    }

    /// The privacy score from unique values (`ScanReport.groups`): each
    /// group counts once. Same rules as `privacyScore(...findings:)` below.
    public static func privacyScore(conversationCount: Int, scannedMessageCount: Int, groups: [FindingGroup]) -> Int? {
        guard conversationCount > 0, scannedMessageCount > 0 else { return nil }
        return score(severities: groups.map(\.severity))
    }

    /// The privacy score, from 0 to 100 (higher is better), or `nil` when
    /// there were no conversations or no scanned messages.
    ///
    /// Rules, in this order:
    /// 1. Count **unique** findings: same kind + same masked value counts
    ///    once (the same SSN pasted into 20 chats is one problem, not 20).
    ///    (`ScanReport` itself uses `privacyScore(...groups:)`, which counts
    ///    by the real value instead, so two different passwords count twice.)
    /// 2. Start at 100.
    ///    - Each unique **red** finding: −10.
    ///    - Each unique **yellow** finding: −2, but yellow takes off at most 20 in total.
    /// 3. **Cap:** if there is at least one red finding, the score is at most 59
    ///    ("Needs attention"). Even one exposed secret is a real risk, no
    ///    matter how many clean chats you have.
    /// 4. Clamp to 0...100.
    ///
    /// Examples: no findings → 100. 5 yellow → 90. 20 yellow → 80 (the yellow
    /// limit). 1 red → 90, capped to 59. 2 red + 5 yellow → 70, capped to 59.
    /// 6 red → 40. 12 red → 0.
    ///
    /// Note: in this version, two different values with the same mask (for
    /// example two passwords, which are always `********`) count as one,
    /// because `ReportFinding` only keeps masked values.
    public static func privacyScore(conversationCount: Int, scannedMessageCount: Int, findings: [ReportFinding]) -> Int? {
        guard conversationCount > 0, scannedMessageCount > 0 else { return nil }

        // 1. Unique findings by kind + masked value, keeping the worst severity.
        var unique: [String: Severity] = [:]
        for finding in findings {
            let key = finding.kind.rawValue + "|" + finding.maskedValue
            unique[key] = max(unique[key] ?? .safe, finding.severity)
        }
        return score(severities: Array(unique.values))
    }

    /// Steps 2-4 of the score: one severity per unique value.
    private static func score(severities: [Severity]) -> Int {
        let red = severities.filter { $0 == .danger }.count
        let yellow = severities.filter { $0 == .caution }.count

        // 2. Deductions.
        var score = 100 - 10 * red - min(2 * yellow, 20)
        // 3. Cap when anything is red.
        if red > 0 { score = min(score, 59) }
        // 4. Clamp.
        return max(0, min(100, score))
    }

    /// Month key like "2026-01".
    static func monthKey(_ date: Date, calendar: Calendar) -> String {
        let parts = calendar.dateComponents([.year, .month], from: date)
        return String(format: "%04d-%02d", parts.year ?? 0, parts.month ?? 0)
    }

    /// The month of a date as one number: year * 12 + (month - 1).
    /// Only for calendars with 12 months a year and no year resets
    /// (Gregorian, ISO 8601). Years before year 1 count down from 0, so the
    /// numbers stay in order across the era change.
    static func monthIndex(_ date: Date, calendar: Calendar) -> Int {
        let parts = calendar.dateComponents([.era, .year, .month], from: date)
        let year = parts.year ?? 0
        let ordered = parts.era == 0 ? 1 - year : year
        return ordered * 12 + (parts.month ?? 1) - 1
    }

    /// The same text as `monthKey(_:calendar:)` for a `monthIndex` number.
    static func monthKey(index: Int) -> String {
        let ordered = Int((Double(index) / 12).rounded(.down))
        let month = index - ordered * 12 + 1
        let year = ordered <= 0 ? 1 - ordered : ordered   // the calendar shows years before 1 as positive
        // Same as String(format: "%04d-%02d"), but much faster for ~100,000 months.
        let yearText = String(year)
        let yearPadding = String(repeating: "0", count: max(0, 4 - yearText.count))
        return yearPadding + yearText + (month < 10 ? "-0" : "-") + String(month)
    }

    private static func buildMonths(messages: [Message], findings: [ReportFinding], calendar: Calendar) -> [MonthStats] {
        // Gregorian months can be counted with plain numbers, which stays fast
        // even when the dates are thousands of years apart. Other calendars
        // (for example with 13 months or eras that restart the year count)
        // keep the month-by-month walk.
        if calendar.identifier == .gregorian || calendar.identifier == .iso8601 {
            return buildMonthsByNumber(messages: messages, findings: findings, calendar: calendar)
        }
        return buildMonthsByWalking(messages: messages, findings: findings, calendar: calendar)
    }

    /// One Calendar call per date; the months in between are filled in by
    /// counting from the first to the last month number.
    private static func buildMonthsByNumber(messages: [Message], findings: [ReportFinding], calendar: Calendar) -> [MonthStats] {
        var messagesPer: [Int: Int] = [:]
        var userPer: [Int: Int] = [:]
        var findingsPer: [Int: [Severity: Int]] = [:]
        var first = Int.max
        var last = Int.min

        for message in messages {
            guard let date = message.createdAt else { continue }
            let index = monthIndex(date, calendar: calendar)
            messagesPer[index, default: 0] += 1
            if message.role == .user { userPer[index, default: 0] += 1 }
            first = min(first, index)
            last = max(last, index)
        }
        for finding in findings {
            guard let date = finding.messageDate else { continue }
            let index = monthIndex(date, calendar: calendar)
            findingsPer[index, default: [:]][finding.severity, default: 0] += 1
            first = min(first, index)
            last = max(last, index)
        }
        guard first <= last else { return [] }

        // Every month from the first to the last, so months without activity
        // still appear (with zeros) on the chart.
        return (first...last).map { index in
            let perSeverity = findingsPer[index] ?? [:]
            return MonthStats(
                month: monthKey(index: index),
                messages: messagesPer[index] ?? 0,
                userMessages: userPer[index] ?? 0,
                safeFindings: perSeverity[.safe] ?? 0,
                cautionFindings: perSeverity[.caution] ?? 0,
                dangerFindings: perSeverity[.danger] ?? 0
            )
        }
    }

    private static func buildMonthsByWalking(messages: [Message], findings: [ReportFinding], calendar: Calendar) -> [MonthStats] {
        var messagesPer: [String: Int] = [:]
        var userPer: [String: Int] = [:]
        var findingsPer: [String: [Severity: Int]] = [:]
        var allDates: [Date] = []

        for message in messages {
            guard let date = message.createdAt else { continue }
            let key = monthKey(date, calendar: calendar)
            messagesPer[key, default: 0] += 1
            if message.role == .user { userPer[key, default: 0] += 1 }
            allDates.append(date)
        }
        for finding in findings {
            guard let date = finding.messageDate else { continue }
            findingsPer[monthKey(date, calendar: calendar), default: [:]][finding.severity, default: 0] += 1
            allDates.append(date)
        }

        // Walk month by month from the first to the last date, so months
        // without activity still appear (with zeros) on the chart.
        guard let first = allDates.min(), let last = allDates.max(),
              var month = calendar.dateInterval(of: .month, for: first)?.start else { return [] }
        let lastKey = monthKey(last, calendar: calendar)
        var result: [MonthStats] = []
        while true {
            let key = monthKey(month, calendar: calendar)
            let perSeverity = findingsPer[key] ?? [:]
            result.append(MonthStats(
                month: key,
                messages: messagesPer[key] ?? 0,
                userMessages: userPer[key] ?? 0,
                safeFindings: perSeverity[.safe] ?? 0,
                cautionFindings: perSeverity[.caution] ?? 0,
                dangerFindings: perSeverity[.danger] ?? 0
            ))
            if key == lastKey { break }
            guard let next = calendar.date(byAdding: .month, value: 1, to: month) else { break }
            month = next
        }
        return result
    }
}
