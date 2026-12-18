import SwiftUI

/// Screen 3: offline scan progress.
struct ScanView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 24) {
            Spacer()
            ProgressView()
                .controlSize(.extraLarge)
            Text("Scanning on your iPhone…")
                .font(.title2.bold())
            if let progress = model.progress {
                Text("\(progress.conversationsScanned) conversations checked")
                    .font(.headline)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .contentTransition(.numericText())
            } else {
                Text("Opening your export")
                    .foregroundStyle(.secondary)
            }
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
