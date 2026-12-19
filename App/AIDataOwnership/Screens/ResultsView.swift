import ExportImportKit
import SwiftUI

/// Screen 4: scan results. Values are always masked. Opens the recap
/// slides and the dashboard.
struct ResultsView: View {
    @Environment(AppModel.self) private var model
    let summary: ScanSummary
    @State private var confirmDelete = false
    @State private var showRecap = false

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

            Section("Explore") {
                Button {
                    showRecap = true
                } label: {
                    Label("Your AI Recap", systemImage: "sparkles.rectangle.stack")
                }
                NavigationLink {
                    DashboardView(summary: summary)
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
        .fullScreenCover(isPresented: $showRecap) {
            RecapView(recap: RecapData(report: summary.report))
        }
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
                .lineLimit(1)
                .minimumScaleFactor(0.7)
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
