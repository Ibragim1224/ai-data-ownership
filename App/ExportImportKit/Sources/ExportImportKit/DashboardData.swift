import AIDataOwnershipCore
import Foundation

/// The numbers behind the dashboard charts, worked out from a scan.
///
/// Counts, months and the most private month come straight from the core
/// `ScanReport`; only chart-specific groupings (chats by worst severity,
/// chats per kind, chats to review) are worked out here.
/// Holds only counts, titles, dates and kinds: never message text.
public struct DashboardData: Sendable {

    /// One slice of the "chats by risk" donut.
    public struct RiskSlice: Sendable, Identifiable, Hashable {
        public let severity: Severity
        public let chatCount: Int
        public var id: Severity { severity }
    }

    /// One bar of the "findings by type" chart.
    public struct KindCount: Sendable, Identifiable, Hashable {
        public let kind: FindingKind
        public let count: Int
        /// Number of different chats this kind was found in.
        public let chatCount: Int
        public var id: FindingKind { kind }
    }

    /// One month on the timeline.
    public struct MonthCount: Sendable, Identifiable, Hashable {
        /// First moment of the month.
        public let month: Date
        public let findings: Int
        public let userMessages: Int
        public var id: Date { month }
    }

    /// A chat with findings, for the "chats to review" list.
    public struct TopConversation: Sendable, Identifiable, Hashable {
        public let id: String
        public let title: String
        public let findingCount: Int
        public let worstSeverity: Severity
        public let lastFindingDate: Date?
    }

    public let totalFindings: Int
    /// Most severe first, then the clean chats (green). Empty slices are left out.
    public let chatsByRisk: [RiskSlice]
    /// Only kinds that were found, most first.
    public let findingsByKind: [KindCount]
    /// Every month from the first to the last chat, including empty months.
    public let months: [MonthCount]
    /// The month with the most findings (nil when there are none).
    public let mostPrivateMonth: MonthCount?
    /// Chats with the most findings, at most `topLimit`.
    public let topConversations: [TopConversation]

    public init(report: ScanReport, calendar: Calendar = .current, topLimit: Int = 5) {
        let findings = report.findings
        totalFindings = report.findingCount

        // Chats by risk: each chat counts once, at its worst severity.
        var worstByChat: [String: Severity] = [:]
        for finding in findings {
            worstByChat[finding.conversationId] = max(worstByChat[finding.conversationId] ?? .safe, finding.severity)
        }
        let cleanChats = max(0, report.conversationCount - worstByChat.filter { $0.value > .safe }.count)
        var slices: [RiskSlice] = [Severity.danger, .caution].map { severity in
            RiskSlice(severity: severity, chatCount: worstByChat.values.filter { $0 == severity }.count)
        }
        slices.append(RiskSlice(severity: .safe, chatCount: cleanChats))
        chatsByRisk = slices.filter { $0.chatCount > 0 }

        // Findings by type: order and counts from the report.
        let chatsPerKind = Dictionary(grouping: findings, by: \.kind).mapValues { Set($0.map(\.conversationId)).count }
        findingsByKind = report.findingsByKind.map {
            KindCount(kind: $0.kind, count: $0.count, chatCount: chatsPerKind[$0.kind] ?? 0)
        }

        // Timeline: the report's months (already gap-free).
        let timeline = report.months.compactMap { stats -> MonthCount? in
            guard let month = Self.monthStart(stats.month, calendar: calendar) else { return nil }
            return MonthCount(
                month: month,
                findings: stats.safeFindings + stats.attentionFindings,
                userMessages: stats.userMessages
            )
        }
        months = timeline
        mostPrivateMonth = report.mostPrivateMonth
            .flatMap { Self.monthStart($0, calendar: calendar) }
            .flatMap { key in timeline.first { $0.month == key } }

        // Chats to review: worst severity first, then most findings, then newest.
        topConversations = Dictionary(grouping: findings, by: \.conversationId)
            .map { id, items in
                TopConversation(
                    id: id,
                    title: items[0].conversationTitle,
                    findingCount: items.count,
                    worstSeverity: items.map(\.severity).max() ?? .safe,
                    lastFindingDate: items.compactMap(\.messageDate).max()
                )
            }
            .sorted {
                ($0.worstSeverity, $0.findingCount, $0.lastFindingDate ?? .distantPast, $1.id)
                    > ($1.worstSeverity, $1.findingCount, $1.lastFindingDate ?? .distantPast, $0.id)
            }
            .prefix(topLimit)
            .map { $0 }
    }

    /// "2026-01" → first moment of January 2026 in `calendar`.
    static func monthStart(_ key: String, calendar: Calendar) -> Date? {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 2 else { return nil }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: 1))
    }
}
