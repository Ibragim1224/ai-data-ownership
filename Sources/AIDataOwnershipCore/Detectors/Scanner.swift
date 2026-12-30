/// Runs every detector over every message and returns masked findings.
///
/// By default only messages written by the **user** are scanned (those are
/// the ones that leak the user's own data). Set `includeAssistantMessages`
/// to also scan the AI's replies. System and tool messages are never scanned.
///
/// Earlier versions of edited messages (`Conversation.earlierMessages`) are
/// scanned with the same rules, after the visible messages of the same chat.
/// They only add values that were not already found in that chat.
///
/// A user message can hold a private value that no detector recognizes
/// ("River#22 — is that good enough?"), while the AI's answer names it ("Your
/// password River#22 is too short"). So when the AI's replies are not scanned
/// themselves, they are still read to learn such values. A value is reported
/// only if the user wrote it in the same chat, and always on the user's
/// message (see `addValuesNamedInAnswers`).
public struct Scanner: Sendable {
    public let detectors: [any Detector]
    public let includeAssistantMessages: Bool

    public init(detectors: [any Detector], includeAssistantMessages: Bool = false) {
        self.detectors = detectors
        self.includeAssistantMessages = includeAssistantMessages
    }

    public func scan(_ conversations: [Conversation]) -> [Finding] {
        conversations.flatMap(scan)
    }

    /// One scanned message.
    private struct ScannedMessage {
        let message: Message
        let fromEarlierVersion: Bool
        /// Everything the detectors found in it, in text order.
        let found: [Finding]
        /// What goes into the result, in text order.
        var reported: [Finding]
    }

    private func scan(_ conversation: Conversation) -> [Finding] {
        // The values reported in this chat so far.
        var reported = Set<ReportedValue>()
        var scanned: [ScannedMessage] = []
        for message in conversation.messages where shouldScan(message) {
            let found = scan(message, in: conversation, fromEarlierVersion: false)
            reported.formUnion(found.map(ReportedValue.init))
            scanned.append(ScannedMessage(message: message, fromEarlierVersion: false, found: found, reported: found))
        }
        // An edit usually keeps most of the text, so a value that is
        // already reported in this chat is not reported again.
        for message in conversation.earlierMessages where shouldScan(message) {
            let found = scan(message, in: conversation, fromEarlierVersion: true)
            let new = found.filter { reported.insert(ReportedValue($0)).inserted }
            scanned.append(ScannedMessage(message: message, fromEarlierVersion: true, found: found, reported: new))
        }
        if !includeAssistantMessages {
            addValuesNamedInAnswers(of: conversation, to: &scanned)
        }
        return scanned.flatMap(\.reported)
    }

    /// The same kind and the same value (compared by fingerprint).
    private struct ReportedValue: Hashable {
        let kind: FindingKind
        let fingerprint: ValueFingerprint?

        init(_ finding: Finding) {
            kind = finding.kind
            fingerprint = finding.valueFingerprint
        }
    }

    /// Every finding in one message, in text order.
    private func scan(_ message: Message, in conversation: Conversation, fromEarlierVersion: Bool) -> [Finding] {
        matches(in: message.text).map {
            finding(for: $0, in: message, of: conversation, fromEarlierVersion: fromEarlierVersion)
        }
    }

    private func matches(in text: String) -> [DetectedMatch] {
        Self.matches(of: detectors, in: text)
    }

    private func finding(
        for match: DetectedMatch, in message: Message, of conversation: Conversation, fromEarlierVersion: Bool
    ) -> Finding {
        // The full value exists only inside this function: it is masked
        // for display and fingerprinted for grouping, then dropped.
        let value = String(message.text[match.range])
        return Finding(
            kind: match.kind,
            severity: match.kind.severity,
            conversationId: conversation.id,
            messageId: message.id,
            role: message.role,
            maskedValue: Masker.mask(value, kind: match.kind),
            range: match.range,
            fromEarlierVersion: fromEarlierVersion,
            valueFingerprint: ValueFingerprint(value, kind: match.kind)
        )
    }

    private func shouldScan(_ message: Message) -> Bool {
        switch message.role {
        case .user: true
        case .assistant: includeAssistantMessages
        case .system, .tool, .unknown: false
        }
    }

    // MARK: - Values named in the AI's answers

    /// Adds values that the detectors find in an AI answer and that the user
    /// wrote in the same chat, before or after that answer.
    ///
    /// Each value is added at most once, to the first message that has it, and
    /// only if the chat has no finding for it yet. Findings that are already
    /// there never change. The values stay in memory only.
    private func addValuesNamedInAnswers(of conversation: Conversation, to scanned: inout [ScannedMessage]) {
        guard !scanned.isEmpty else { return }   // the user wrote nothing

        var candidates: [KnownValue] = []
        var parts: [KnownValue] = []   // after the whole values, because of two equal ones the first is kept
        for message in conversation.messages + conversation.earlierMessages where message.role == .assistant {
            for match in matches(in: message.text) {
                let values = KnownValue.values(kind: match.kind, range: match.range, in: message.text)
                candidates += values.prefix(1)
                parts += values.dropFirst()
            }
        }
        guard !candidates.isEmpty else { return }
        candidates += parts

        var reported = Set<String>()
        for item in scanned {
            for finding in item.reported {
                reported.formUnion(KnownValue.names(ofReported: finding.range, kind: finding.kind, in: item.message.text))
            }
        }
        candidates.removeAll { $0.isReported(in: reported) }
        // If two answers give one value different kinds, the most severe wins.
        let finder = KnownValueDetector(Severity.allCases.reversed().flatMap { severity in
            candidates.filter { $0.kind.severity == severity }
        })

        for i in scanned.indices {
            let new = Self.newMatches(of: finder, in: scanned[i], reported: &reported)
            guard !new.isEmpty else { continue }
            let (message, isEarlier) = (scanned[i].message, scanned[i].fromEarlierVersion)
            scanned[i].reported += new.map {
                finding(for: $0, in: message, of: conversation, fromEarlierVersion: isEarlier)
            }
            scanned[i].reported.sort { $0.range.lowerBound < $1.range.lowerBound }
        }
    }

    /// The values of `finder` to add to one message: not in `reported` yet,
    /// and not over a finding or over each other. When two values overlap, the
    /// most severe is kept, then the longest, then the earliest.
    private static func newMatches(
        of finder: KnownValueDetector, in item: ScannedMessage, reported: inout Set<String>
    ) -> [DetectedMatch] {
        let text = item.message.text
        let matches = finder.matches(in: text)
            .filter { !finder.values[$0.value].isReported(in: reported) }
            .sorted { a, b in
                let (first, second) = (finder.values[a.value].kind.severity, finder.values[b.value].kind.severity)
                if first != second { return first > second }
                if a.bytes.count != b.bytes.count { return a.bytes.count > b.bytes.count }
                if a.bytes.lowerBound != b.bytes.lowerBound { return a.bytes.lowerBound < b.bytes.lowerBound }
                return a.value < b.value
            }
        guard !matches.isEmpty else { return [] }

        // Which bytes of the text already belong to a finding.
        var isTaken = [Bool](repeating: false, count: text.utf8.count)
        var index = text.utf8.startIndex
        var offset = 0
        for finding in item.found {   // in text order, so this walks through the text once
            offset += text.utf8.distance(from: index, to: finding.range.lowerBound)
            let end = offset + text.utf8.distance(from: finding.range.lowerBound, to: finding.range.upperBound)
            for i in offset..<end { isTaken[i] = true }
            index = finding.range.upperBound
            offset = end
        }

        var kept: [KnownValueDetector.Match] = []
        for match in matches {
            let value = finder.values[match.value]
            guard !value.isReported(in: reported), !isTaken[match.bytes].contains(true) else { continue }
            for i in match.bytes { isTaken[i] = true }
            reported.formUnion(value.names)
            kept.append(match)
        }
        let ranges = KnownValueDetector.stringRanges(kept.map(\.bytes), in: text)
        return zip(kept, ranges).map { DetectedMatch(kind: finder.values[$0.value].kind, range: $1) }
    }

    // MARK: - Overlaps

    /// When matches overlap (e.g. two detectors flag the same digits), keep
    /// only one: the most severe, then the longest, then the earliest.
    /// Returns the kept matches in text order.
    static func removeOverlaps(_ matches: [DetectedMatch], in text: String) -> [DetectedMatch] {
        // In text order. Matches with the same start keep the detectors' order.
        let sorted = matches.enumerated().filter { !$0.element.range.isEmpty }.sorted { a, b in
            let (first, second) = (a.element.range.lowerBound, b.element.range.lowerBound)
            return first != second ? first < second : a.offset < b.offset
        }.map(\.element)

        // Only neighbors can overlap. So the matches are split into clusters
        // that share no text, and only matches in one cluster are compared.
        // A long answer with thousands of matches has thousands of small clusters.
        var kept: [DetectedMatch] = []
        var start = 0
        while start < sorted.count {
            var end = start + 1
            var upperBound = sorted[start].range.upperBound
            while end < sorted.count, sorted[end].range.lowerBound < upperBound {
                upperBound = max(upperBound, sorted[end].range.upperBound)
                end += 1
            }
            kept += end - start == 1 ? [sorted[start]] : bestMatches(in: sorted[start..<end], of: text)
            start = end
        }
        return kept
    }

    /// The overlap rule for one cluster.
    private static func bestMatches(in cluster: ArraySlice<DetectedMatch>, of text: String) -> [DetectedMatch] {
        let ranked = cluster
            .map { (match: $0, length: text.distance(from: $0.range.lowerBound, to: $0.range.upperBound)) }
            .enumerated()
            .sorted { a, b in
                let (first, second) = (a.element, b.element)
                if first.match.kind.severity != second.match.kind.severity {
                    return first.match.kind.severity > second.match.kind.severity
                }
                if first.length != second.length { return first.length > second.length }
                return a.offset < b.offset   // the earliest, then the detectors' order
            }

        var kept: [DetectedMatch] = []
        for (_, item) in ranked where !kept.contains(where: { $0.range.overlaps(item.match.range) }) {
            kept.append(item.match)
        }
        return kept.sorted { $0.range.lowerBound < $1.range.lowerBound }
    }
}
