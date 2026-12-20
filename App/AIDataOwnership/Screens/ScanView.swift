import SwiftUI

/// Screen 3: offline scan progress.
struct ScanView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 24) {
            Spacer()
            Image(systemName: "magnifyingglass.circle.fill")
                .font(.system(size: 64))
                .foregroundStyle(.tint)
                .symbolEffect(.pulse, isActive: !reduceMotion)
            Text("Scanning on your iPhone…")
                .font(.title2.bold())
            VStack(spacing: 10) {
                ProgressView(value: model.progress?.fraction ?? 0)
                    .progressViewStyle(.linear)
                    .tint(.accentColor)
                    .scaleEffect(x: 1, y: 2.5)
                    .animation(reduceMotion ? nil : .linear(duration: 0.2), value: model.progress?.fraction)
                    .accessibilityLabel("Scan progress")
                    .accessibilityValue("\(model.progress?.percent ?? 0) percent")
                HStack {
                    if let progress = model.progress, progress.totalConversations > 0 {
                        Text("\(progress.conversationsScanned.formatted()) of \(progress.totalConversations.formatted()) conversations")
                    } else {
                        Text("Opening your export")
                    }
                    Spacer()
                    Text("\(model.progress?.percent ?? 0)%")
                        .bold()
                        .contentTransition(.numericText())
                }
                .font(.subheadline)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            }
            .padding(.horizontal, 24)
            Label("Works offline. Nothing leaves this device.", systemImage: "wifi.slash")
                .font(.footnote)
                .foregroundStyle(.secondary)
            Spacer()
            Button("Cancel", role: .cancel) { model.cancelScan() }
                .padding(.bottom)
        }
        .padding()
        .navigationBarBackButtonHidden()
    }
}

/// Shown when the picked file can't be imported.
struct ImportFailedView: View {
    @Environment(AppModel.self) private var model
    let message: String

    var body: some View {
        ContentUnavailableView {
            Label("Couldn't open the file", systemImage: "exclamationmark.triangle")
        } description: {
            Text(message)
        } actions: {
            Button("Try again") { model.deleteEverything() }
                .buttonStyle(.borderedProminent)
        }
    }
}
