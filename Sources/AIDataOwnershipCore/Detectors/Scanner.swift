/// Runs every detector over every message and returns masked findings.
///
/// By default only messages written by the **user** are scanned (those are
/// the ones that leak the user's own data). Set `includeAssistantMessages`
/// to also scan the AI's replies. System and tool messages are never scanned.
///
/// Earlier versions of edited messages (`Conversation.earlierMessages`) are
/// scanned with the same rules, after the visible messages of the same chat.
/// They only add values that were not already found in that chat.
public struct Scanner: Sendable {
    public let detectors: [any Detector]
    public let includeAssistantMessages: Bool

    public init(detectors: [any Detector], includeAssistantMessages: Bool = false) {
        self.detectors = detectors
        self.includeAssistantMessages = includeAssistantMessages
    }

    public func scan(_ conversations: [Conversation]) -> [Finding] {
        var findings: [Finding] = []
        for conversation in conversations {
            // The values reported in this chat so far.
            var reported = Set<ReportedValue>()
            for message in conversation.messages where shouldScan(message) {
                for finding in scan(message, in: conversation, fromEarlierVersion: false) {
                    reported.insert(ReportedValue(finding))
                    findings.append(finding)
                }
            }
            // An edit usually keeps most of the text, so a value that is
            // already reported in this chat is not reported again.
            for message in conversation.earlierMessages where shouldScan(message) {
                for finding in scan(message, in: conversation, fromEarlierVersion: true)
                where reported.insert(ReportedValue(finding)).inserted {
                    findings.append(finding)
                }
            }
        }
        return findings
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
        let matches = detectors.flatMap { $0.detect(in: message.text) }
        return Self.removeOverlaps(matches, in: message.text).map { match in
            // The full value exists only inside this closure: it is masked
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
    }

    private func shouldScan(_ message: Message) -> Bool {
        switch message.role {
        case .user: true
        case .assistant: includeAssistantMessages
        case .system, .tool, .unknown: false
        }
    }

    /// When matches overlap (e.g. two detectors flag the same digits), keep
    /// only one: the most severe, then the longest, then the earliest.
    /// Returns the kept matches in text order.
    static func removeOverlaps(_ matches: [DetectedMatch], in text: String) -> [DetectedMatch] {
        func length(_ m: DetectedMatch) -> Int { text.distance(from: m.range.lowerBound, to: m.range.upperBound) }

        let ranked = matches.filter { !$0.range.isEmpty }.sorted { a, b in
            if a.kind.severity != b.kind.severity { return a.kind.severity > b.kind.severity }
            if length(a) != length(b) { return length(a) > length(b) }
            return a.range.lowerBound < b.range.lowerBound
        }

        var kept: [DetectedMatch] = []
        for match in ranked where !kept.contains(where: { $0.range.overlaps(match.range) }) {
            kept.append(match)
        }
        return kept.sorted { $0.range.lowerBound < $1.range.lowerBound }
    }
}
