import AIDataOwnershipCore
import Foundation

/// One masked finding, ready for the UI.
///
/// Holds only the masked value and where it was found (conversation title
/// and date). It never holds the message text.
public struct ScanFinding: Sendable, Identifiable, Hashable {
    public let id: Int
    public let kind: FindingKind
    public let severity: Severity
    public let maskedValue: String
    public let conversationId: String
    public let conversationTitle: String
    /// When the message was sent (falls back to the conversation date).
    public let date: Date?
}

/// What the scan screen shows. Recap and dashboard numbers will come from the
/// core report (issue #8) when it is ready.
public struct ScanSummary: Sendable {
    public let conversationCount: Int
    public let userMessageCount: Int
    public let firstDate: Date?
    public let lastDate: Date?
    public let findings: [ScanFinding]
    /// How many messages the user wrote per month (key: first moment of the month).
    public let userMessagesByMonth: [Date: Int]

    public init(
        conversationCount: Int,
        userMessageCount: Int,
        firstDate: Date?,
        lastDate: Date?,
        findings: [ScanFinding],
        userMessagesByMonth: [Date: Int] = [:]
    ) {
        self.conversationCount = conversationCount
        self.userMessageCount = userMessageCount
        self.firstDate = firstDate
        self.lastDate = lastDate
        self.findings = findings
        self.userMessagesByMonth = userMessagesByMonth
    }

    public func count(_ severity: Severity) -> Int {
        findings.filter { $0.severity == severity }.count
    }
}

/// Progress while scanning (the total isn't known until the end, the file is streamed).
public struct ScanProgress: Sendable {
    public let conversationsScanned: Int
    public let findingsSoFar: Int
}

/// The detectors the app runs.
///
/// Only detectors already merged into the core are listed. Add new ones here
/// as they land (cards #5, secrets #6, bank/ID #7).
public enum DetectorRegistry {
    public static var all: [any Detector] {
        [SSNDetector()]
    }
}

/// Runs the core parser and detectors over a `conversations.json`.
public enum ScanEngine {

    /// Scans one conversation at a time, so memory stays low for big exports.
    /// Checks for cancellation between conversations.
    public static func scan(
        conversationsAt url: URL,
        detectors: [any Detector] = DetectorRegistry.all,
        calendar: Calendar = .current,
        progress: (ScanProgress) -> Void = { _ in }
    ) throws -> ScanSummary {
        let scanner = Scanner(detectors: detectors)
        var conversationCount = 0
        var userMessageCount = 0
        var firstDate: Date?
        var lastDate: Date?
        var findings: [ScanFinding] = []
        var userMessagesByMonth: [Date: Int] = [:]

        try ChatGPTExportParser.forEachConversation(contentsOf: url) { conversation in
            try Task.checkCancellation()
            conversationCount += 1

            var messageDates: [String: Date] = [:]
            for message in conversation.messages {
                let date = message.createdAt ?? conversation.createdAt
                if message.role == .user {
                    userMessageCount += 1
                    if let date, let month = calendar.dateInterval(of: .month, for: date)?.start {
                        userMessagesByMonth[month, default: 0] += 1
                    }
                }
                if let date {
                    messageDates[message.id] = date
                    firstDate = min(firstDate ?? date, date)
                    lastDate = max(lastDate ?? date, date)
                }
            }

            for finding in scanner.scan([conversation]) {
                findings.append(ScanFinding(
                    id: findings.count,
                    kind: finding.kind,
                    severity: finding.severity,
                    maskedValue: finding.maskedValue,
                    conversationId: conversation.id,
                    conversationTitle: conversation.title,
                    date: messageDates[finding.messageId] ?? conversation.createdAt
                ))
            }

            if conversationCount % 25 == 0 {
                progress(ScanProgress(conversationsScanned: conversationCount, findingsSoFar: findings.count))
            }
        }
        progress(ScanProgress(conversationsScanned: conversationCount, findingsSoFar: findings.count))

        return ScanSummary(
            conversationCount: conversationCount,
            userMessageCount: userMessageCount,
            firstDate: firstDate,
            lastDate: lastDate,
            findings: findings.sorted { ($0.severity, $0.date ?? .distantPast) > ($1.severity, $1.date ?? .distantPast) },
            userMessagesByMonth: userMessagesByMonth
        )
    }
}
