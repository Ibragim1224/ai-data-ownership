import AIDataOwnershipCore
import Foundation

/// The numbers behind the recap slides and the share card, built from the
/// core `ScanReport`.
///
/// Chat titles are never copied here: titles can contain sensitive data, so
/// top chats are called "Chat 1", "Chat 2", ... Masked values are not copied
/// either. Only counts, kinds, months and the score.
public struct RecapData: Sendable, Equatable {

    /// Which story to tell.
    public enum State: Sendable, Equatable {
        /// Nothing was scanned (no chats or no messages of the user).
        case noData
        /// Scanned, and nothing was found.
        case clean
        /// Scanned, with findings.
        case findings
    }

    /// One full-screen slide, in order.
    public enum Slide: String, Sendable, Equatable, CaseIterable, Identifiable {
        case intro
        case noData
        case chats
        case findings
        case mostPrivateMonth
        case topKinds
        case topChats
        case score
        case nextSteps
        case summary
        public var id: String { rawValue }
    }

    public struct KindCount: Sendable, Equatable, Identifiable {
        public let kind: FindingKind
        public let count: Int
        public var id: FindingKind { kind }
    }

    /// A chat with red findings. `label` is "Chat 1", "Chat 2", ... never the title.
    public struct ChatCount: Sendable, Equatable, Identifiable {
        public let label: String
        public let redCount: Int
        public var id: String { label }
    }

    public struct MonthCount: Sendable, Equatable {
        /// First moment of the month.
        public let month: Date
        /// Yellow + red findings that month.
        public let count: Int
    }

    public let state: State
    public let slides: [Slide]

    public let conversationCount: Int
    public let userMessageCount: Int
    public let firstDate: Date?
    public let lastDate: Date?
    /// "2024" or "2023–2025", or nil without dates. Years only, never days.
    public let years: String?

    public let totalFindings: Int
    public let dangerCount: Int
    public let cautionCount: Int
    /// Chats with no yellow or red finding.
    public let cleanChatCount: Int

    public let mostPrivateMonth: MonthCount?
    /// At most 3, most first.
    public let topKinds: [KindCount]
    /// At most 5, from the report's top red chats.
    public let topChats: [ChatCount]
    /// Every kind that was found, most first (for the next-steps slide).
    public let kindsToFix: [FindingKind]

    /// 0...100, or nil when there's no data.
    public let score: Int?
    public let band: ScanReport.PrivacyBand?

    public init(report: ScanReport, calendar: Calendar = .current) {
        conversationCount = report.conversationCount
        userMessageCount = report.userMessageCount
        firstDate = report.firstMessageDate
        lastDate = report.lastMessageDate
        years = Self.years(report.firstMessageDate, report.lastMessageDate, calendar: calendar)

        func count(_ severity: Severity) -> Int {
            report.findingsBySeverity.first { $0.severity == severity }?.count ?? 0
        }
        dangerCount = count(.danger)
        cautionCount = count(.caution)
        totalFindings = report.findingCount
        let chatsNeedingAttention = Set(report.findings.filter { $0.severity > .safe }.map(\.conversationId)).count
        cleanChatCount = max(0, report.conversationCount - chatsNeedingAttention)

        mostPrivateMonth = report.mostPrivateMonth.flatMap { key in
            guard let stats = report.months.first(where: { $0.month == key }),
                  let date = DashboardData.monthStart(key, calendar: calendar) else { return nil }
            return MonthCount(month: date, count: stats.attentionFindings)
        }
        topKinds = report.findingsByKind.prefix(3).map { KindCount(kind: $0.kind, count: $0.count) }
        kindsToFix = report.findingsByKind.map(\.kind)
        topChats = report.topRedConversations.enumerated().map { index, chat in
            ChatCount(label: "Chat \(index + 1)", redCount: chat.count)
        }

        score = report.privacyScore
        band = report.privacyBand

        if report.privacyScore == nil {
            state = .noData
        } else if report.findingCount == 0 {
            state = .clean
        } else {
            state = .findings
        }

        switch state {
        case .noData:
            slides = [.intro, .noData]
        case .clean:
            slides = [.intro, .chats, .findings, .score, .summary]
        case .findings:
            var list: [Slide] = [.intro, .chats, .findings]
            if mostPrivateMonth != nil { list.append(.mostPrivateMonth) }
            if !topKinds.isEmpty { list.append(.topKinds) }
            if !topChats.isEmpty { list.append(.topChats) }
            list += [.score, .nextSteps, .summary]
            slides = list
        }
    }

    /// What the share image may show: numbers only.
    public var shareCard: ShareCard {
        ShareCard(
            score: score,
            band: band,
            dangerCount: dangerCount,
            cautionCount: cautionCount,
            cleanChatCount: cleanChatCount,
            conversationCount: conversationCount,
            years: years
        )
    }

    static func years(_ first: Date?, _ last: Date?, calendar: Calendar) -> String? {
        guard let first, let last else { return nil }
        let a = calendar.component(.year, from: first)
        let b = calendar.component(.year, from: last)
        return a == b ? "\(a)" : "\(a)–\(b)"
    }
}

/// The only thing that can leave the app, and only when the user taps Share.
/// Numbers only: no titles, no masked values, no dates beyond the year.
public struct ShareCard: Sendable, Equatable {
    public let score: Int?
    public let band: ScanReport.PrivacyBand?
    public let dangerCount: Int
    public let cautionCount: Int
    public let cleanChatCount: Int
    public let conversationCount: Int
    public let years: String?
}
