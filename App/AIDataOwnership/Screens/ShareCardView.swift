import ExportImportKit
import SwiftUI

/// The image people can share: numbers only.
///
/// Shows the score, the band, counts by severity and how many chats were
/// checked, plus the year range. Never chat titles, masked values or exact
/// dates. Rendered on the phone with `ImageRenderer`; it leaves the app only
/// when the user taps Share.
struct ShareCardView: View {
    let card: ShareCard

    /// 9:16, like a story. Rendered at 3x (1080 × 1920 pixels).
    static let size = CGSize(width: 360, height: 640)

    var body: some View {
        ZStack {
            LinearGradient(colors: card.band.gradient, startPoint: .topLeading, endPoint: .bottomTrailing)
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    Label("Data Ownership", systemImage: "lock.shield.fill")
                        .font(.subheadline.weight(.bold))
                    Spacer()
                    if let years = card.years {
                        Text(years).font(.subheadline.weight(.bold))
                    }
                }
                .opacity(0.9)

                Text("My AI privacy recap")
                    .font(.system(size: 34, weight: .black, design: .rounded))
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 8)

                VStack(alignment: .leading, spacing: 0) {
                    Text("Privacy score").font(.headline).opacity(0.85)
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(card.score.map { "\($0)" } ?? "–")
                            .font(.system(size: 110, weight: .black, design: .rounded))
                            .monospacedDigit()
                        Text("/100").font(.title.bold()).opacity(0.8)
                    }
                    Text(card.band?.displayName ?? "No data")
                        .font(.title2.bold())
                        .padding(.horizontal, 14).padding(.vertical, 6)
                        .background(.white.opacity(0.22), in: .capsule)
                }

                Spacer(minLength: 0)

                VStack(spacing: 8) {
                    row(Severity.danger.symbolName, "Needs attention", card.dangerCount)
                    row(Severity.caution.symbolName, "Caution", card.cautionCount)
                    row(Severity.safe.symbolName, "Clean chats", card.cleanChatCount)
                    row("bubble.left.and.bubble.right.fill", "Chats checked", card.conversationCount)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text("Checked on my iPhone. Nothing was uploaded.")
                    Text("Not affiliated with OpenAI, Anthropic or Google.")
                }
                .font(.caption2.weight(.medium))
                .opacity(0.8)
            }
            .padding(28)
            .foregroundStyle(.white)
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .environment(\.colorScheme, .dark)
    }

    private func row(_ symbol: String, _ label: String, _ value: Int) -> some View {
        HStack {
            Image(systemName: symbol).frame(width: 24)
            Text(label)
            Spacer()
            Text(value, format: .number).monospacedDigit().bold()
        }
        .font(.headline)
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(.white.opacity(0.16), in: .rect(cornerRadius: 12))
    }

    /// Draws the card into an image on the phone.
    @MainActor
    static func render(_ card: ShareCard) -> UIImage? {
        let renderer = ImageRenderer(content: ShareCardView(card: card))
        renderer.scale = 3
        renderer.isOpaque = true
        return renderer.uiImage
    }
}

// MARK: - Fake data for previews only

extension RecapData {
    /// Made-up chats and findings, never real data.
    static var previewMixed: RecapData {
        let dummy = "x"
        let date = Date(timeIntervalSince1970: 1_709_251_200)
        let conversations = (0..<40).map { index in
            Conversation(id: "c\(index)", title: "Fake chat \(index)", createdAt: date, updatedAt: nil,
                         messages: [Message(id: "m\(index)", role: .user, text: "", createdAt: date.addingTimeInterval(Double(index) * 86_400 * 9))])
        }
        let findings = [(1, FindingKind.ssn, "***-**-1111"), (1, .ssn, "***-**-1111"), (4, .creditCard, "**** 1111"), (9, .ssn, "***-**-2222")]
            .map { chat, kind, masked in
                Finding(kind: kind, severity: .danger, conversationId: "c\(chat)", messageId: "m\(chat)", role: .user,
                        maskedValue: masked, range: dummy.startIndex..<dummy.endIndex)
            }
        return RecapData(report: ScanReport(conversations: conversations, findings: findings))
    }

    static var previewClean: RecapData {
        let date = Date(timeIntervalSince1970: 1_709_251_200)
        let conversations = (0..<12).map { index in
            Conversation(id: "c\(index)", title: "Fake chat", createdAt: date, updatedAt: nil,
                         messages: [Message(id: "m\(index)", role: .user, text: "", createdAt: date)])
        }
        return RecapData(report: ScanReport(conversations: conversations, findings: []))
    }
}

#Preview("Share card") {
    ShareCardView(card: RecapData.previewMixed.shareCard)
}
