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

/// What the app shows after a scan.
///
/// `report` is the core `ScanReport`: the one source of truth for counts,
/// months, the score and the top chats. `findings` is the same list sorted
/// for the results screen (worst first, then newest). Only masked values.
public struct ScanSummary: Sendable {
    public let report: ScanReport
    public let findings: [ScanFinding]

    public init(report: ScanReport) {
        self.report = report
        findings = report.findings.enumerated()
            .map { index, finding in
                ScanFinding(
                    id: index,
                    kind: finding.kind,
                    severity: finding.severity,
                    maskedValue: finding.maskedValue,
                    conversationId: finding.conversationId,
                    conversationTitle: finding.conversationTitle,
                    date: finding.messageDate
                )
            }
            .sorted { ($0.severity, $0.date ?? .distantPast, $1.id) > ($1.severity, $1.date ?? .distantPast, $0.id) }
    }

    public var conversationCount: Int { report.conversationCount }
    public var userMessageCount: Int { report.userMessageCount }
    public var firstDate: Date? { report.firstMessageDate }
    public var lastDate: Date? { report.lastMessageDate }

    public func count(_ severity: Severity) -> Int {
        report.findingsBySeverity.first { $0.severity == severity }?.count ?? 0
    }
}

/// Progress while scanning (the total isn't known until the end, the file is streamed).
public struct ScanProgress: Sendable, Equatable {
    public let conversationsScanned: Int
    public let findingsSoFar: Int
    /// All conversations in the export (counted quickly before the scan).
    public let totalConversations: Int
    /// 0...1 for the progress bar. Never goes down, and is 1 when the scan ends.
    public let fraction: Double

    public init(conversationsScanned: Int, findingsSoFar: Int, totalConversations: Int, fraction: Double) {
        self.conversationsScanned = conversationsScanned
        self.findingsSoFar = findingsSoFar
        self.totalConversations = totalConversations
        self.fraction = fraction
    }

    /// Whole percent, 0...100.
    public var percent: Int { Int((fraction * 100).rounded(.down)) }
}

/// The detectors the app runs.
///
/// Uses the core's list of merged detectors (`AIDataOwnershipCore.defaultDetectors`, red + yellow).
/// Chat titles are masked with the same list (`Masker.titleBaselineDetectors`),
/// so the app and the core can't drift apart (checked in ExportImportKitTests).
public enum DetectorRegistry {
    public static var all: [any Detector] {
        AIDataOwnershipCore.defaultDetectors
    }
}

/// Runs the core parser and detectors over a `conversations.json`.
public enum ScanEngine {

    /// Scans one `conversations.json`.
    public static func scan(
        conversationsAt url: URL,
        detectors: [any Detector] = DetectorRegistry.all,
        calendar: Calendar = .current,
        progress: (ScanProgress) -> Void = { _ in }
    ) throws -> ScanSummary {
        try scan(conversationsAt: [url], detectors: detectors, calendar: calendar, progress: progress)
    }

    /// Scans several conversation files (`conversations-000.json`, ...) as one export.
    ///
    /// Scans one conversation at a time, so memory stays low for big exports.
    /// Checks for cancellation between conversations.
    public static func scan(
        conversationsAt urls: [URL],
        detectors: [any Detector] = DetectorRegistry.all,
        calendar: Calendar = .current,
        progress: (ScanProgress) -> Void = { _ in }
    ) throws -> ScanSummary {
        let scanner = Scanner(detectors: detectors)
        // The report only needs ids, titles, roles and dates, so each chat is
        // kept without its message text once it has been scanned. Only messages
        // with a finding keep their text: the report masks the same value in titles.
        var conversations: [Conversation] = []
        var findings: [Finding] = []

        // Quick count first, so the bar can show a real percentage.
        let total = urls.reduce(0) { $0 + ConversationCounter.count(contentsOf: $1) }
        var tracker = ProgressTracker(total: total)
        progress(tracker.start())

        for url in urls {
            try ChatGPTExportParser.forEachConversation(contentsOf: url, firstNumber: conversations.count) { conversation in
                try Task.checkCancellation()
                let chatFindings = scanner.scan([conversation])
                findings.append(contentsOf: chatFindings)
                let idsWithFindings = Set(chatFindings.map(\.messageId))
                func withoutText(_ message: Message) -> Message {
                    if idsWithFindings.contains(message.id) { return message }
                    return Message(id: message.id, role: message.role, text: "", createdAt: message.createdAt)
                }
                conversations.append(Conversation(
                    id: conversation.id,
                    title: conversation.title,
                    createdAt: conversation.createdAt,
                    updatedAt: conversation.updatedAt,
                    messages: conversation.messages.map(withoutText),
                    // Kept so findings from earlier versions keep their date.
                    earlierMessages: conversation.earlierMessages.map(withoutText),
                    uploads: conversation.uploads,
                    hasUser: conversation.hasUser
                ))
                if let update = tracker.advance(scanned: conversations.count, findings: findings.count) {
                    progress(update)
                }
            }
        }

        let report = ScanReport(
            conversations: conversations,
            findings: findings,
            source: "chatgpt",
            calendar: calendar,
            // Mask titles with the same detectors that scanned the messages
            // (the core always adds its own title baseline on top).
            titleDetectors: detectors
        )
        // 100% only once the report is built too.
        progress(tracker.finish(scanned: conversations.count, findings: findings.count))
        return ScanSummary(report: report)
    }
}

/// Turns "N of total conversations scanned" into progress updates.
///
/// Throttled: an update is sent only when the whole percent goes up, so a
/// huge export sends at most about 100 updates and the scan isn't slowed by
/// the UI. The fraction never goes down, stays below 1 until the end, and
/// `finish` always sends exactly 1.
struct ProgressTracker {
    let total: Int
    private var lastPercent = -1

    init(total: Int) { self.total = total }

    mutating func start() -> ScanProgress {
        lastPercent = 0
        return ScanProgress(conversationsScanned: 0, findingsSoFar: 0, totalConversations: total, fraction: 0)
    }

    mutating func advance(scanned: Int, findings: Int) -> ScanProgress? {
        guard total > 0 else { return nil }
        // Cap at 99% until the end: the count is only an estimate, and the
        // report still has to be built.
        let fraction = min(Double(scanned) / Double(total), 0.99)
        let percent = Int((fraction * 100).rounded(.down))
        guard percent > lastPercent else { return nil }
        lastPercent = percent
        return ScanProgress(conversationsScanned: scanned, findingsSoFar: findings, totalConversations: total, fraction: fraction)
    }

    mutating func finish(scanned: Int, findings: Int) -> ScanProgress {
        lastPercent = 100
        return ScanProgress(conversationsScanned: scanned, findingsSoFar: findings, totalConversations: max(total, scanned), fraction: 1)
    }
}
