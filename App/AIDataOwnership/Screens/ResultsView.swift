import ExportImportKit
import SwiftUI

/// Screen 4: scan results (placeholder list). Values are always masked.
/// The recap slides and chart dashboard come later (after core issue #8).
struct ResultsView: View {
    @Environment(AppModel.self) private var model
    let summary: ScanSummary
    @State private var confirmDelete = false

    var body: some View {
        List {
            Section {
                HStack(spacing: 12) {
                    SeverityTile(severity: .danger, count: summary.count(.danger))
                    SeverityTile(severity: .caution, count: summary.count(.caution))
                    SeverityTile(severity: .safe, count: summary.conversationCount - Set(summary.findings.map(\.conversationId)).count, label: "Clean chats")
                }
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            }

            Section {
                LabeledContent("Conversations", value: summary.conversationCount, format: .number)
                LabeledContent("Your messages", value: summary.userMessageCount, format: .number)
                if let first = summary.firstDate, let last = summary.lastDate {
                    LabeledContent("Time span", value: "\(first.formatted(.dateTime.month(.abbreviated).year())) – \(last.formatted(.dateTime.month(.abbreviated).year()))")
                }
            }

            Section("Coming soon") {
                NavigationLink {
                    ComingSoonView(
                        icon: "sparkles.rectangle.stack",
                        title: "Your AI Recap",
                        text: "Swipeable story slides with your numbers, like \"You talked to your AI 1,284 times\" and a privacy score."
                    )
                } label: {
                    Label("Your AI Recap", systemImage: "sparkles.rectangle.stack")
                }
                NavigationLink {
                    ComingSoonView(
                        icon: "chart.pie",
                        title: "Dashboard",
                        text: "Charts by severity, by type and by month, with one next step for each finding."
                    )
                } label: {
                    Label("Dashboard", systemImage: "chart.pie")
                }
            }

            Section {
                if summary.findings.isEmpty {
                    ContentUnavailableView(
                        "Nothing sensitive found",
                        systemImage: "checkmark.shield",
                        description: Text("No matches for the checks available so far. More checks are coming.")
                    )
                } else {
                    ForEach(summary.findings) { finding in
                        FindingRow(finding: finding)
                    }
                }
            } header: {
                Text("Findings (\(summary.findings.count))")
            } footer: {
                Text("Values are always masked. Your original file was not changed, and the app's copy is already deleted.")
            }

            Section {
                Button("Delete everything", systemImage: "trash", role: .destructive) {
                    confirmDelete = true
                }
            }
        }
        .navigationTitle("Results")
        .confirmationDialog("Delete all results from this app?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete everything", role: .destructive) { model.deleteEverything() }
        } message: {
            Text("Your export file in Files is not touched. You can delete it there yourself.")
        }
    }
}

private struct SeverityTile: View {
    let severity: Severity
    let count: Int
    var label: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Image(systemName: severity.symbolName)
                .foregroundStyle(severity.color)
            Text(count, format: .number)
                .font(.title.bold())
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.5)
            Text(label ?? severity.title)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(severity.color.opacity(0.12), in: .rect(cornerRadius: 14))
    }
}

private struct FindingRow: View {
    let finding: ScanFinding

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Circle()
                .fill(finding.severity.color)
                .frame(width: 10, height: 10)
                .padding(.top, 6)
            VStack(alignment: .leading, spacing: 4) {
                Text(finding.kind.displayName)
                    .font(.headline)
                Text(finding.maskedValue)
                    .font(.body.monospaced())
                Text(finding.conversationTitle.isEmpty ? "Untitled chat" : finding.conversationTitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if let date = finding.date {
                    Text(date, format: .dateTime.day().month(.abbreviated).year())
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Placeholder for the recap slides and the chart dashboard.
struct ComingSoonView: View {
    let icon: String
    let title: LocalizedStringKey
    let text: LocalizedStringKey

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: icon)
        } description: {
            Text(text)
        } actions: {
            Text("Coming soon").font(.footnote.bold()).foregroundStyle(.secondary)
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

extension Severity {
    var color: Color {
        switch self {
        case .safe: .green
        case .caution: .yellow
        case .danger: .red
        }
    }

    var title: String {
        switch self {
        case .safe: "Safe"
        case .caution: "Caution"
        case .danger: "Danger"
        }
    }

    var symbolName: String {
        switch self {
        case .safe: "checkmark.shield.fill"
        case .caution: "exclamationmark.triangle.fill"
        case .danger: "xmark.octagon.fill"
        }
    }
}
