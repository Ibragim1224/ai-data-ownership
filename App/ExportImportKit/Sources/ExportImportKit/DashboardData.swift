import AIDataOwnershipCore
import Foundation

/// The numbers behind the dashboard charts, worked out from a scan.
///
/// Built on the app side for now. When the core report (issue #8) lands,
/// this can be filled from that report instead; the charts stay the same.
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

    public init(summary: ScanSummary, calendar: Calendar = .current, topLimit: Int = 5) {
        let findings = summary.findings
        totalFindings = findings.count

        // Chats by risk: each chat counts once, at its worst severity.
        var worstByChat: [String: Severity] = [:]
        for finding in findings {
            worstByChat[finding.conversationId] = max(worstByChat[finding.conversationId] ?? .safe, finding.severity)
        }
        let cleanChats = max(0, summary.conversationCount - worstByChat.filter { $0.value > .safe }.count)
        var slices: [RiskSlice] = [Severity.danger, .caution].map { severity in
            RiskSlice(severity: severity, chatCount: worstByChat.values.filter { $0 == severity }.count)
        }
        slices.append(RiskSlice(severity: .safe, chatCount: cleanChats))
        chatsByRisk = slices.filter { $0.chatCount > 0 }

        // Findings by type.
        findingsByKind = Dictionary(grouping: findings, by: \.kind)
            .map { kind, items in
                KindCount(kind: kind, count: items.count, chatCount: Set(items.map(\.conversationId)).count)
            }
            .sorted { ($0.count, $1.kind.rawValue) > ($1.count, $0.kind.rawValue) }

        // Timeline: one entry per month, with no gaps.
        var findingsByMonth: [Date: Int] = [:]
        for finding in findings {
            if let date = finding.date, let month = calendar.dateInterval(of: .month, for: date)?.start {
                findingsByMonth[month, default: 0] += 1
            }
        }
        let allMonths = Set(findingsByMonth.keys).union(summary.userMessagesByMonth.keys)
        var timeline: [MonthCount] = []
        if let first = allMonths.min(), let last = allMonths.max() {
            var month = first
            while month <= last {
                timeline.append(MonthCount(
                    month: month,
                    findings: findingsByMonth[month] ?? 0,
                    userMessages: summary.userMessagesByMonth[month] ?? 0
                ))
                guard let next = calendar.date(byAdding: .month, value: 1, to: month) else { break }
                month = next
            }
        }
        months = timeline
        mostPrivateMonth = timeline.filter { $0.findings > 0 }.max { ($0.findings, $1.month) < ($1.findings, $0.month) }

        // Chats to review.
        topConversations = Dictionary(grouping: findings, by: \.conversationId)
            .map { id, items in
                TopConversation(
                    id: id,
                    title: items[0].conversationTitle,
                    findingCount: items.count,
                    worstSeverity: items.map(\.severity).max() ?? .safe,
                    lastFindingDate: items.compactMap(\.date).max()
                )
            }
            .sorted {
                ($0.worstSeverity, $0.findingCount, $0.lastFindingDate ?? .distantPast)
                    > ($1.worstSeverity, $1.findingCount, $1.lastFindingDate ?? .distantPast)
            }
            .prefix(topLimit)
            .map { $0 }
    }
}
