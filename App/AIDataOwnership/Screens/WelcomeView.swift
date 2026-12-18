import SwiftUI

/// Screen 1: the privacy promise and consent.
struct WelcomeView: View {
    let onAgree: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    VStack(alignment: .leading, spacing: 12) {
                        Image(systemName: "lock.shield.fill")
                            .font(.system(size: 56))
                            .foregroundStyle(.tint)
                        Text("Own your AI data")
                            .font(.largeTitle.bold())
                        Text("See what private information you have shared in your AI chats, like card numbers or ID numbers.")
                            .font(.title3)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.top, 40)

                    VStack(alignment: .leading, spacing: 20) {
                        PromiseRow(
                            icon: "iphone",
                            title: "100% on your iPhone",
                            text: "Your file is read only on this device. Nothing is uploaded, ever."
                        )
                        PromiseRow(
                            icon: "person.crop.circle.badge.xmark",
                            title: "No account, no tracking",
                            text: "No sign-up, no ads, no analytics."
                        )
                        PromiseRow(
                            icon: "eye.slash",
                            title: "Always masked",
                            text: "Findings are shown hidden, like ***\u{2011}**\u{2011}1234."
                        )
                        PromiseRow(
                            icon: "trash",
                            title: "Delete anytime",
                            text: "The app deletes its copy of your file after the scan. One tap clears the results."
                        )
                    }

                    Text("Works with your official ChatGPT data export. Not affiliated with OpenAI, Anthropic or Google.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 24)
            }

            VStack(spacing: 10) {
                Button(action: onAgree) {
                    Text("I agree, let's start")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)

                Text("By tapping, you agree the app reads the file you pick, on this device only.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .padding(24)
        }
    }
}

private struct PromiseRow: View {
    let icon: String
    let title: LocalizedStringKey
    /// Plain text (not Markdown), so masks like ***-**-1234 show as typed.
    let text: String

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            Image(systemName: icon)
                .font(.title2)
                .foregroundStyle(.tint)
                .frame(width: 36)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                Text(text).foregroundStyle(.secondary)
            }
        }
    }
}

#Preview {
    WelcomeView {}
}
