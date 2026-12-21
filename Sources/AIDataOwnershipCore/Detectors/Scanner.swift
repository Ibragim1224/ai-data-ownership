/// Runs every detector over every message and returns masked findings.
///
/// By default only messages written by the **user** are scanned (those are
/// the ones that leak the user's own data). Set `includeAssistantMessages`
/// to also scan the AI's replies. System and tool messages are never scanned.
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
            for message in conversation.messages where shouldScan(message) {
                let matches = detectors.flatMap { $0.detect(in: message.text) }
                for match in Self.removeOverlaps(matches, in: message.text) {
                    // The full value exists only inside this loop: it is masked
                    // for display and fingerprinted for grouping, then dropped.
                    let value = String(message.text[match.range])
                    findings.append(Finding(
                        kind: match.kind,
                        severity: match.kind.severity,
                        conversationId: conversation.id,
                        messageId: message.id,
                        role: message.role,
                        maskedValue: Masker.mask(value, kind: match.kind),
                        range: match.range,
                        valueFingerprint: ValueFingerprint(value, kind: match.kind)
                    ))
                }
            }
        }
        return findings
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
