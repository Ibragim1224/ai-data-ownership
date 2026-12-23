import Charts
import ExportImportKit
import SwiftUI

/// The dashboard: charts by risk, by type and by month, chats to review,
/// and one next step per type of finding. Calm and specific, never scary
/// (see research/2026-12-17-dashboard-design.md in the lab repo).
/// Built only from counts, titles, dates and masked values.
struct DashboardView: View {
    let summary: ScanSummary
    private let data: DashboardData

    init(summary: ScanSummary) {
        self.summary = summary
        self.data = DashboardData(report: summary.report)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                ChatsByRiskCard(data: data, conversationCount: summary.conversationCount)
                if !data.findingsByKind.isEmpty {
                    FindingsByKindCard(data: data)
                }
                if !data.months.isEmpty {
                    TimelineCard(data: data)
                }
                if !data.topConversations.isEmpty {
                    ChatsToReviewCard(data: data)
                }
                if !data.findingsByKind.isEmpty {
                    NextStepsCard(data: data)
                }
                Label("Everything was checked on this iPhone. Nothing left your device.", systemImage: "lock.iphone")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 4)
            }
            .padding()
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("Dashboard")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(headline)
                .font(.title2.bold())
            Text("\(summary.conversationCount.formatted()) chats and \(summary.userMessageCount.formatted()) of your messages checked.")
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 4)
    }

    private var headline: String {
        switch data.totalFindings {
        case 0: "Scan finished. Nothing to review."
        case 1: "Scan finished. 1 thing to review."
        default: "Scan finished. \(data.totalFindings.formatted()) things to review."
        }
    }
}

// MARK: - Cards

/// A white rounded card with a title.
private struct Card<Content: View>: View {
    let title: String
    var subtitle: String?
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                if let subtitle {
                    Text(subtitle).font(.subheadline).foregroundStyle(.secondary)
                }
            }
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 20))
    }
}

/// Donut: how many chats need attention, need a look, or are clean.
private struct ChatsByRiskCard: View {
    let data: DashboardData
    let conversationCount: Int

    /// A few risky chats among thousands would be an invisible sliver, so every
    /// non-empty slice gets at least 4% of the ring. The numbers next to the
    /// chart (and VoiceOver) always show the exact counts.
    private func visibleSize(_ slice: DashboardData.RiskSlice) -> Double {
        let total = Double(data.chatsByRisk.reduce(0) { $0 + $1.chatCount })
        return max(Double(slice.chatCount), total * 0.04)
    }

    var body: some View {
        Card(title: "Chats by risk", subtitle: "Each chat counts once, by its most sensitive finding.") {
            HStack(spacing: 20) {
                Chart(data.chatsByRisk) { slice in
                    SectorMark(
                        angle: .value("Chats", visibleSize(slice)),
                        innerRadius: .ratio(0.62),
                        angularInset: 1.5
                    )
                    .cornerRadius(4)
                    .foregroundStyle(slice.severity.color)
                    .accessibilityLabel(slice.severity == .safe ? "Clean" : slice.severity.title)
                    .accessibilityValue("\(slice.chatCount) \(slice.chatCount == 1 ? "chat" : "chats")")
                }
                .chartBackground { _ in
                    VStack(spacing: 0) {
                        Text(conversationCount, format: .number)
                            .font(.title3.bold())
                            .minimumScaleFactor(0.5)
                            .lineLimit(1)
                        Text("chats").font(.caption).foregroundStyle(.secondary)
                    }
                    .padding(28)
                }
                .frame(width: 150, height: 150)

                VStack(alignment: .leading, spacing: 12) {
                    ForEach(data.chatsByRisk) { slice in
                        HStack(spacing: 8) {
                            Image(systemName: slice.severity.symbolName)
                                .foregroundStyle(slice.severity.color)
                            VStack(alignment: .leading, spacing: 0) {
                                Text(slice.chatCount, format: .number).font(.headline).monospacedDigit()
                                Text(slice.severity == .safe ? "Clean" : slice.severity.title)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
    }
}

/// Horizontal bars: how many of each type were found.
private struct FindingsByKindCard: View {
    let data: DashboardData

    var body: some View {
        Card(title: "What was found", subtitle: "Only types that were found are shown.") {
            Chart(data.findingsByKind) { item in
                BarMark(
                    x: .value("Findings", item.count),
                    y: .value("Type", item.kind.displayName)
                )
                .foregroundStyle(item.kind.severity.color.gradient)
                .cornerRadius(6)
                .annotation(position: .top, alignment: .leading) {
                    Text(item.kind.displayName)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .annotation(position: .trailing) {
                    Text(item.count, format: .number)
                        .font(.caption.bold())
                        .foregroundStyle(.secondary)
                }
                .accessibilityLabel(item.kind.displayName)
                .accessibilityValue("\(item.count) found in \(item.chatCount) \(item.chatCount == 1 ? "chat" : "chats")")
            }
            .chartXAxis(.hidden)
            .chartYAxis(.hidden)
            .frame(height: CGFloat(data.findingsByKind.count) * 56)
        }
    }
}

/// Bars per month: findings, or the user's own messages.
private struct TimelineCard: View {
    enum Series: String, CaseIterable, Identifiable {
        case findings = "Findings"
        case messages = "Your messages"
        var id: Self { self }
    }

    let data: DashboardData
    @State private var series: Series = .findings

    var body: some View {
        Card(title: "Over time", subtitle: subtitle) {
            Picker("Show", selection: $series) {
                ForEach(Series.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)

            Chart(data.months) { month in
                BarMark(
                    x: .value("Month", month.month, unit: .month),
                    y: .value(series.rawValue, value(month))
                )
                .foregroundStyle(series == .findings ? Color.red.gradient : Color.accentColor.gradient)
                .accessibilityLabel(month.month.formatted(.dateTime.month(.wide).year()))
                .accessibilityValue(accessibilityValue(month))
            }
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 4)) {
                    AxisGridLine()
                    AxisValueLabel(format: .dateTime.month(.abbreviated).year(.twoDigits))
                }
            }
            .frame(height: 180)
            .animation(.default, value: series)
        }
    }

    private func value(_ month: DashboardData.MonthCount) -> Int {
        series == .findings ? month.findings : month.userMessages
    }

    private func accessibilityValue(_ month: DashboardData.MonthCount) -> String {
        let count = value(month)
        switch series {
        case .findings: return "\(count) \(count == 1 ? "finding" : "findings")"
        case .messages: return "\(count) \(count == 1 ? "message" : "messages")"
        }
    }

    private var subtitle: String {
        guard let top = data.mostPrivateMonth else { return "No findings in any month." }
        let name = top.month.formatted(.dateTime.month(.wide).year())
        return "Most private month: \(name) (\(top.findings) \(top.findings == 1 ? "finding" : "findings"))."
    }
}

/// The chats with the most sensitive findings.
private struct ChatsToReviewCard: View {
    let data: DashboardData

    var body: some View {
        Card(title: "Chats to review", subtitle: "Start with these. You can delete them in your AI app.") {
            VStack(spacing: 0) {
                ForEach(Array(data.topConversations.enumerated()), id: \.element.id) { index, chat in
                    if index > 0 { Divider().padding(.leading, 36) }
                    HStack(spacing: 12) {
                        Image(systemName: chat.worstSeverity.symbolName)
                            .foregroundStyle(chat.worstSeverity.color)
                            .frame(width: 24)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(chat.title.isEmpty ? "Untitled chat" : chat.title)
                                .lineLimit(1)
                            if let date = chat.lastFindingDate {
                                Text(date, format: .dateTime.day().month(.abbreviated).year())
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        Text("\(chat.findingCount) \(chat.findingCount == 1 ? "item" : "items")")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 10)
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }
}

/// One clear next step per type that was found.
private struct NextStepsCard: View {
    let data: DashboardData

    var body: some View {
        Card(title: "What you can do") {
            VStack(alignment: .leading, spacing: 14) {
                ForEach(data.findingsByKind) { item in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.kind.displayName).font(.subheadline.bold())
                        Text("Found in \(item.chatCount) \(item.chatCount == 1 ? "chat" : "chats"). \(item.kind.nextStep)")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                Text("To delete a chat: open it in your AI app, tap the chat's menu, then Delete.")
                    .font(.subheadline)
                Text("Seeing a finding doesn't mean your data was misused.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

extension FindingKind {
    /// One short, specific next step (no scary words).
    var nextStep: String {
        switch self {
        case .ssn:
            "Delete those chats. If you're worried, you can freeze your credit for free at the three credit bureaus."
        case .creditCard:
            "Delete those chats and check your statements. Your bank can give you a new card number."
        case .apiKey:
            "Treat the key as exposed: revoke it in that service's settings and create a new one."
        case .password:
            "Change that password, and anywhere you reused it. A password manager makes this easy."
        case .privateKey:
            "Treat the key as exposed: replace it and remove the old one where it's used."
        case .bankAccount, .iban:
            "Delete those chats and keep an eye on your account for payments you don't know."
        case .passport:
            "Delete those chats. If you're worried, ask your passport office what to do."
        case .email:
            "Often fine to share. If you'd rather keep it private, delete those chats."
        case .phone:
            "Often fine to share. If you'd rather keep it private, delete those chats."
        }
    }
}

#Preview {
    NavigationStack {
        DashboardView(summary: ScanSummary(report: ScanReport(conversations: [], findings: [])))
    }
}
