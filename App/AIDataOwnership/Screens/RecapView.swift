import ExportImportKit
import SwiftUI

/// "Your AI privacy recap": full-screen story slides.
///
/// Swipe, or tap the right side for the next slide and the left side to go
/// back. Built only from `RecapData` (counts, kinds, months, the score):
/// no chat titles and no masked values. Respects Reduce Motion.
struct RecapView: View {
    let recap: RecapData
    @Environment(\.dismiss) private var dismiss
    @State private var index = 0

    private var slides: [RecapData.Slide] { recap.slides }

    var body: some View {
        ZStack(alignment: .top) {
            TabView(selection: $index) {
                ForEach(Array(slides.enumerated()), id: \.element) { offset, slide in
                    SlideView(slide: slide, recap: recap, isActive: offset == index, close: { dismiss() })
                        .tag(offset)
                        .contentShape(Rectangle())
                        .onTapGesture { location in tap(at: location) }
                        .accessibilityAction(named: "Next slide") { go(by: 1) }
                        .accessibilityAction(named: "Previous slide") { go(by: -1) }
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .ignoresSafeArea()

            topBar
        }
        .preferredColorScheme(.dark)
        .statusBarHidden()
    }

    private var topBar: some View {
        VStack(spacing: 12) {
            HStack(spacing: 4) {
                ForEach(slides.indices, id: \.self) { i in
                    Capsule()
                        .fill(.white.opacity(i <= index ? 0.95 : 0.3))
                        .frame(height: 3)
                }
            }
            .accessibilityElement()
            .accessibilityLabel("Slide \(index + 1) of \(slides.count)")

            HStack {
                Label("Checked on this iPhone", systemImage: "lock.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.8))
                Spacer()
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.headline)
                        .foregroundStyle(.white)
                        .frame(width: 36, height: 36)
                        .background(.white.opacity(0.18), in: .circle)
                }
                .accessibilityLabel("Close recap")
            }
        }
        .padding(.horizontal)
        .padding(.top, 8)
    }

    private func tap(at location: CGPoint) {
        let width = UIScreen.main.bounds.width
        go(by: location.x < width / 3 ? -1 : 1)
    }

    private func go(by step: Int) {
        let next = index + step
        guard slides.indices.contains(next) else { return }
        withAnimation(.easeInOut(duration: 0.3)) { index = next }
    }
}

// MARK: - One slide

private struct SlideView: View {
    let slide: RecapData.Slide
    let recap: RecapData
    let isActive: Bool
    let close: () -> Void

    var body: some View {
        ZStack {
            LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
                .ignoresSafeArea()
            VStack(alignment: .leading, spacing: 20) {
                Spacer(minLength: 90)
                content
                Spacer(minLength: 40)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 28)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder private var content: some View {
        switch slide {
        case .intro: IntroSlide(recap: recap, isActive: isActive)
        case .noData: NoDataSlide(isActive: isActive, close: close)
        case .chats: ChatsSlide(recap: recap, isActive: isActive)
        case .findings: FindingsSlide(recap: recap, isActive: isActive)
        case .mostPrivateMonth: MonthSlide(recap: recap, isActive: isActive)
        case .topKinds: TopKindsSlide(recap: recap, isActive: isActive)
        case .topChats: TopChatsSlide(recap: recap, isActive: isActive)
        case .score: ScoreSlide(recap: recap, isActive: isActive)
        case .nextSteps: NextStepsSlide(recap: recap, isActive: isActive)
        case .summary: SummarySlide(recap: recap, isActive: isActive, close: close)
        }
    }

    private var colors: [Color] {
        switch slide {
        case .intro: [Color(red: 0.36, green: 0.16, blue: 0.85), Color(red: 0.93, green: 0.27, blue: 0.62)]
        case .noData: [Color(red: 0.25, green: 0.27, blue: 0.35), Color(red: 0.45, green: 0.47, blue: 0.56)]
        case .chats: [Color(red: 0.05, green: 0.36, blue: 0.85), Color(red: 0.05, green: 0.72, blue: 0.78)]
        case .findings:
            recap.totalFindings == 0
                ? [Color(red: 0.05, green: 0.55, blue: 0.35), Color(red: 0.42, green: 0.80, blue: 0.30)]
                : [Color(red: 0.88, green: 0.22, blue: 0.20), Color(red: 0.98, green: 0.55, blue: 0.15)]
        case .mostPrivateMonth: [Color(red: 0.75, green: 0.10, blue: 0.45), Color(red: 0.45, green: 0.10, blue: 0.75)]
        case .topKinds: [Color(red: 0.02, green: 0.45, blue: 0.45), Color(red: 0.15, green: 0.30, blue: 0.75)]
        case .topChats: [Color(red: 0.55, green: 0.15, blue: 0.15), Color(red: 0.85, green: 0.35, blue: 0.20)]
        case .score: recap.band.gradient
        case .nextSteps: [Color(red: 0.10, green: 0.20, blue: 0.45), Color(red: 0.20, green: 0.50, blue: 0.85)]
        case .summary: [Color(red: 0.12, green: 0.10, blue: 0.30), Color(red: 0.36, green: 0.16, blue: 0.85)]
        }
    }
}

// MARK: - Appear animation

/// Fades in (and, without Reduce Motion, slides up) when the slide is shown.
/// Plays again each time the slide comes back.
private struct Reveal: ViewModifier {
    let isActive: Bool
    let order: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .opacity(isActive ? 1 : 0)
            .offset(y: isActive || reduceMotion ? 0 : 28)
            .scaleEffect(isActive || reduceMotion ? 1 : 0.96, anchor: .leading)
            .animation(
                reduceMotion
                    ? .easeIn(duration: 0.2)
                    : .spring(duration: 0.6, bounce: 0.3).delay(Double(order) * 0.18),
                value: isActive
            )
    }
}

private extension View {
    func reveal(_ isActive: Bool, _ order: Int = 0) -> some View {
        modifier(Reveal(isActive: isActive, order: order))
    }
}

/// Small caption above a big number.
private struct Kicker: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.title3.weight(.semibold))
            .foregroundStyle(.white.opacity(0.85))
    }
}

/// A big bold number.
private struct BigNumber: View {
    let value: Int
    var body: some View {
        Text(value, format: .number)
            .font(.system(size: 96, weight: .black, design: .rounded))
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.4)
    }
}

// MARK: - Slides

private struct IntroSlide: View {
    let recap: RecapData
    let isActive: Bool

    var body: some View {
        Image(systemName: "sparkles")
            .font(.system(size: 56, weight: .bold))
            .reveal(isActive, 0)
        Text("Your AI privacy recap")
            .font(.system(size: 50, weight: .black, design: .rounded))
            .reveal(isActive, 1)
        Text(recap.years.map { "A look back at \($0)." } ?? "A look back at your chats.")
            .font(.title2.weight(.semibold))
            .foregroundStyle(.white.opacity(0.9))
            .reveal(isActive, 2)
        Spacer().frame(height: 30)
        Label("Tap or swipe to start", systemImage: "hand.tap.fill")
            .font(.headline)
            .padding(.horizontal, 18).padding(.vertical, 12)
            .background(.white.opacity(0.18), in: .capsule)
            .reveal(isActive, 3)
    }
}

private struct NoDataSlide: View {
    let isActive: Bool
    let close: () -> Void

    var body: some View {
        Image(systemName: "tray")
            .font(.system(size: 56, weight: .bold))
            .reveal(isActive, 0)
        Text("No data")
            .font(.system(size: 64, weight: .black, design: .rounded))
            .reveal(isActive, 1)
        Text("We couldn't find any of your messages in this file, so there's no score yet. Try the newest export from your AI app.")
            .font(.title3.weight(.medium))
            .foregroundStyle(.white.opacity(0.9))
            .reveal(isActive, 2)
        Button("Close", action: close)
            .buttonStyle(RecapButtonStyle())
            .reveal(isActive, 3)
    }
}

private struct ChatsSlide: View {
    let recap: RecapData
    let isActive: Bool

    var body: some View {
        Kicker(text: "You had")
            .reveal(isActive, 0)
        VStack(alignment: .leading, spacing: 0) {
            BigNumber(value: recap.conversationCount)
            Text(recap.conversationCount == 1 ? "chat with your AI" : "chats with your AI")
                .font(.title.bold())
        }
        .reveal(isActive, 1)
        Text("and wrote \(recap.userMessageCount.formatted()) \(recap.userMessageCount == 1 ? "message" : "messages").")
            .font(.title2.weight(.semibold))
            .reveal(isActive, 2)
        if let range {
            Label(range, systemImage: "calendar")
                .font(.headline)
                .padding(.horizontal, 14).padding(.vertical, 10)
                .background(.white.opacity(0.18), in: .capsule)
                .reveal(isActive, 3)
        }
    }

    private var range: String? {
        guard let first = recap.firstDate, let last = recap.lastDate else { return nil }
        let a = first.formatted(.dateTime.month(.abbreviated).year())
        let b = last.formatted(.dateTime.month(.abbreviated).year())
        return a == b ? a : "\(a) – \(b)"
    }
}

private struct FindingsSlide: View {
    let recap: RecapData
    let isActive: Bool

    var body: some View {
        if recap.totalFindings == 0 {
            Image(systemName: "checkmark.seal.fill")
                .font(.system(size: 64, weight: .bold))
                .reveal(isActive, 0)
            Text("Clean!")
                .font(.system(size: 80, weight: .black, design: .rounded))
                .reveal(isActive, 1)
            Text("We found nothing sensitive in your chats with the checks we have today.")
                .font(.title3.weight(.medium))
                .reveal(isActive, 2)
        } else {
            Kicker(text: "We spotted")
                .reveal(isActive, 0)
            VStack(alignment: .leading, spacing: 0) {
                BigNumber(value: recap.totalFindings)
                Text(recap.totalFindings == 1 ? "thing to review" : "things to review")
                    .font(.title.bold())
            }
            .reveal(isActive, 1)
            VStack(spacing: 10) {
                StatRow(symbol: Severity.danger.symbolName, color: .white, label: "Needs attention", value: recap.dangerCount)
                StatRow(symbol: Severity.caution.symbolName, color: .white, label: "Caution", value: recap.cautionCount)
                StatRow(symbol: Severity.safe.symbolName, color: .white, label: "Clean chats", value: recap.cleanChatCount)
            }
            .reveal(isActive, 2)
            Text("Seeing a finding doesn't mean your data was misused.")
                .font(.subheadline)
                .foregroundStyle(.white.opacity(0.85))
                .reveal(isActive, 3)
        }
    }
}

private struct StatRow: View {
    let symbol: String
    let color: Color
    let label: String
    let value: Int

    var body: some View {
        HStack {
            Image(systemName: symbol).frame(width: 28)
            Text(label)
            Spacer()
            Text(value, format: .number).monospacedDigit().bold()
        }
        .font(.title3.weight(.semibold))
        .foregroundStyle(color)
        .padding(.horizontal, 16).padding(.vertical, 12)
        .background(.white.opacity(0.16), in: .rect(cornerRadius: 14))
        .accessibilityElement(children: .combine)
    }
}

private struct MonthSlide: View {
    let recap: RecapData
    let isActive: Bool

    var body: some View {
        if let month = recap.mostPrivateMonth {
            Kicker(text: "Your most private month was")
                .reveal(isActive, 0)
            Text(month.month.formatted(.dateTime.month(.wide)))
                .font(.system(size: 72, weight: .black, design: .rounded))
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .reveal(isActive, 1)
            Text(month.month.formatted(.dateTime.year()))
                .font(.largeTitle.bold())
                .foregroundStyle(.white.opacity(0.85))
                .reveal(isActive, 2)
            Text("\(month.count) \(month.count == 1 ? "thing" : "things") to review that month.")
                .font(.title2.weight(.semibold))
                .reveal(isActive, 3)
        }
    }
}

private struct TopKindsSlide: View {
    let recap: RecapData
    let isActive: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var maxCount: Int { recap.topKinds.map(\.count).max() ?? 1 }

    var body: some View {
        Kicker(text: "What you shared most")
            .reveal(isActive, 0)
        VStack(alignment: .leading, spacing: 18) {
            ForEach(Array(recap.topKinds.enumerated()), id: \.element.id) { rank, item in
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline) {
                        Text("\(rank + 1)")
                            .font(.system(size: 36, weight: .black, design: .rounded))
                            .frame(width: 34, alignment: .leading)
                        Text(item.kind.displayName)
                            .font(.title3.bold())
                        Spacer()
                        Text(item.count, format: .number).font(.title3.bold()).monospacedDigit()
                    }
                    GeometryReader { geo in
                        Capsule()
                            .fill(.white)
                            .frame(width: isActive ? max(12, geo.size.width * Double(item.count) / Double(maxCount)) : 12)
                            .animation(reduceMotion ? nil : .spring(duration: 0.8).delay(0.3 + Double(rank) * 0.15), value: isActive)
                    }
                    .frame(height: 10)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Number \(rank + 1): \(item.kind.displayName), \(item.count) found")
                .reveal(isActive, rank + 1)
            }
        }
    }
}

private struct TopChatsSlide: View {
    let recap: RecapData
    let isActive: Bool

    var body: some View {
        Kicker(text: "Chats to clean up first")
            .reveal(isActive, 0)
        VStack(spacing: 10) {
            ForEach(Array(recap.topChats.enumerated()), id: \.element.id) { offset, chat in
                HStack {
                    Image(systemName: "bubble.left.and.text.bubble.right.fill").frame(width: 30)
                    Text(chat.label).bold()
                    Spacer()
                    Text("\(chat.redCount) \(chat.redCount == 1 ? "red flag" : "red flags")")
                        .monospacedDigit()
                }
                .font(.title3.weight(.semibold))
                .padding(.horizontal, 16).padding(.vertical, 12)
                .background(.white.opacity(0.16), in: .rect(cornerRadius: 14))
                .accessibilityElement(children: .combine)
                .reveal(isActive, offset + 1)
            }
        }
        Label("Titles are hidden here, because they can hold private info too. The Dashboard shows which chats these are.", systemImage: "eye.slash")
            .font(.subheadline)
            .foregroundStyle(.white.opacity(0.85))
            .reveal(isActive, recap.topChats.count + 1)
    }
}

private struct ScoreSlide: View {
    let recap: RecapData
    let isActive: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = 0

    private var score: Int { recap.score ?? 0 }

    var body: some View {
        Kicker(text: recap.state == .clean ? "Clean! Your privacy score" : "Your privacy score")
            .reveal(isActive, 0)
        ZStack {
            Circle()
                .stroke(.white.opacity(0.2), lineWidth: 18)
            Circle()
                .trim(from: 0, to: Double(shown) / 100)
                .stroke(.white, style: StrokeStyle(lineWidth: 18, lineCap: .round))
                .rotationEffect(.degrees(-90))
            VStack(spacing: 0) {
                Text("\(shown)")
                    .font(.system(size: 88, weight: .black, design: .rounded))
                    .monospacedDigit()
                    .contentTransition(.numericText(value: Double(shown)))
                Text("out of 100")
                    .font(.headline)
                    .foregroundStyle(.white.opacity(0.85))
            }
        }
        .frame(width: 240, height: 240)
        .frame(maxWidth: .infinity)
        .reveal(isActive, 1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Privacy score")
        .accessibilityValue("\(score) out of 100, \(recap.band?.displayName ?? "")")
        .task(id: isActive) { await countUp() }

        if let band = recap.band {
            Text(band.displayName)
                .font(.largeTitle.bold())
                .frame(maxWidth: .infinity)
                .reveal(isActive, 2)
            Text(band.explanation)
                .font(.title3.weight(.medium))
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .foregroundStyle(.white.opacity(0.9))
                .reveal(isActive, 3)
        }
    }

    /// Counts from 0 up to the score (about 1.4 s). With Reduce Motion the
    /// final number shows at once.
    private func countUp() async {
        guard isActive else { shown = 0; return }
        if reduceMotion { shown = score; return }
        shown = 0
        try? await Task.sleep(for: .milliseconds(350))
        let steps = 40
        for step in 1...steps {
            guard !Task.isCancelled else { return }
            let t = Double(step) / Double(steps)
            let eased = 1 - pow(1 - t, 3)
            withAnimation(.linear(duration: 0.03)) { shown = Int((Double(score) * eased).rounded()) }
            try? await Task.sleep(for: .milliseconds(30))
        }
        shown = score
    }
}

private struct NextStepsSlide: View {
    let recap: RecapData
    let isActive: Bool

    var body: some View {
        Kicker(text: "What to do next")
            .reveal(isActive, 0)
        VStack(alignment: .leading, spacing: 14) {
            ForEach(Array(recap.kindsToFix.prefix(3).enumerated()), id: \.element) { offset, kind in
                VStack(alignment: .leading, spacing: 4) {
                    Text(kind.displayName).font(.headline)
                    Text(kind.nextStep).font(.subheadline).foregroundStyle(.white.opacity(0.9))
                }
                .reveal(isActive, offset + 1)
            }
            if recap.kindsToFix.count > 3 {
                let more = recap.kindsToFix.count - 3
                Label("And \(more) more \(more == 1 ? "type" : "types"). The Dashboard has a step for each.", systemImage: "plus.circle")
                    .font(.subheadline.weight(.semibold))
                    .reveal(isActive, 4)
            }
            VStack(alignment: .leading, spacing: 4) {
                Label("Delete a chat", systemImage: "trash").font(.headline)
                Text("Open it in your AI app, tap the chat's menu, then Delete. Then delete the export file from Files.")
                    .font(.subheadline).foregroundStyle(.white.opacity(0.9))
            }
            .reveal(isActive, min(recap.kindsToFix.count, 3) + 2)
        }
        .padding(18)
        .background(.white.opacity(0.14), in: .rect(cornerRadius: 20))
    }
}

private struct SummarySlide: View {
    let recap: RecapData
    let isActive: Bool
    let close: () -> Void
    @State private var image: UIImage?
    @State private var showCard = false

    var body: some View {
        Text("That's your recap")
            .font(.system(size: 40, weight: .black, design: .rounded))
            .reveal(isActive, 0)
        HStack(spacing: 16) {
            Button {
                showCard = true
            } label: {
                ShareCardView(card: recap.shareCard)
                    .frame(width: ShareCardView.size.width, height: ShareCardView.size.height)
                    .scaleEffect(0.42, anchor: .topLeading)
                    .frame(width: ShareCardView.size.width * 0.42, height: ShareCardView.size.height * 0.42, alignment: .topLeading)
                    .clipShape(.rect(cornerRadius: 12))
                    .shadow(radius: 12)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Preview share card")

            VStack(alignment: .leading, spacing: 10) {
                SummaryLine(label: "Score", value: recap.score.map { "\($0)" } ?? "–")
                SummaryLine(label: "Chats", value: recap.conversationCount.formatted())
                SummaryLine(label: "Red", value: recap.dangerCount.formatted())
                SummaryLine(label: "Yellow", value: recap.cautionCount.formatted())
            }
        }
        .reveal(isActive, 1)

        VStack(spacing: 12) {
            if let image {
                ShareLink(
                    item: Image(uiImage: image),
                    preview: SharePreview("My AI privacy recap", image: Image(uiImage: image))
                ) {
                    Label("Share my card", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(RecapButtonStyle())
            }
            Button("Done", action: close)
                .buttonStyle(RecapButtonStyle(filled: false))
            Text("The card shows numbers only: no chat titles, no findings, no dates. It leaves your iPhone only if you share it.")
                .font(.footnote)
                .fixedSize(horizontal: false, vertical: true)
                .foregroundStyle(.white.opacity(0.8))
        }
        .reveal(isActive, 2)
        .task { image = ShareCardView.render(recap.shareCard) }
        .sheet(isPresented: $showCard) {
            ShareCardPreview(card: recap.shareCard, image: image)
        }
    }
}

private struct SummaryLine: View {
    let label: String
    let value: String
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(label).font(.caption.weight(.semibold)).foregroundStyle(.white.opacity(0.75))
            Text(value).font(.title2.bold()).monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }
}

/// Full-size look at the card before sharing.
private struct ShareCardPreview: View {
    let card: ShareCard
    let image: UIImage?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    ShareCardView(card: card)
                        .frame(width: ShareCardView.size.width, height: ShareCardView.size.height)
                        .scaleEffect(0.85)
                        .frame(width: ShareCardView.size.width * 0.85, height: ShareCardView.size.height * 0.85)
                        .clipShape(.rect(cornerRadius: 20))
                    if let image {
                        ShareLink(
                            item: Image(uiImage: image),
                            preview: SharePreview("My AI privacy recap", image: Image(uiImage: image))
                        ) {
                            Label("Share", systemImage: "square.and.arrow.up")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        .padding(.horizontal)
                    }
                }
                .padding(.vertical)
            }
            .navigationTitle("Share card")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }
}

private struct RecapButtonStyle: ButtonStyle {
    var filled = true
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .foregroundStyle(filled ? Color.black : .white)
            .background(filled ? AnyShapeStyle(.white) : AnyShapeStyle(.white.opacity(0.18)), in: .capsule)
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

// MARK: - Band style

extension Optional where Wrapped == ScanReport.PrivacyBand {
    var gradient: [Color] {
        switch self {
        case .good: [Color(red: 0.03, green: 0.55, blue: 0.35), Color(red: 0.30, green: 0.78, blue: 0.40)]
        case .someRisks: [Color(red: 0.85, green: 0.50, blue: 0.05), Color(red: 0.95, green: 0.72, blue: 0.15)]
        case .needsAttention: [Color(red: 0.78, green: 0.12, blue: 0.22), Color(red: 0.95, green: 0.38, blue: 0.25)]
        case nil: [Color(red: 0.25, green: 0.27, blue: 0.35), Color(red: 0.45, green: 0.47, blue: 0.56)]
        }
    }
}

extension ScanReport.PrivacyBand {
    var explanation: String {
        switch self {
        case .good: "Nice! Little or nothing sensitive in your chats."
        case .someRisks: "A few things are worth a look."
        case .needsAttention: "Some private data is sitting in your chats. A few minutes of cleanup fixes it."
        }
    }
}

// MARK: - Previews (fake data only)

#Preview("Mixed") {
    RecapView(recap: .previewMixed)
}

#Preview("Clean") {
    RecapView(recap: .previewClean)
}

#Preview("No data") {
    RecapView(recap: RecapData(report: ScanReport(conversations: [], findings: [])))
}
