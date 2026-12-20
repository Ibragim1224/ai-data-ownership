import SwiftUI
import UniformTypeIdentifiers

/// Screen 2: step-by-step guide to get the official export, then pick the file.
struct ImportGuideView: View {
    @Environment(AppModel.self) private var model
    @State private var showPicker = false

    var body: some View {
        List {
            Section {
                Text("There is no one-tap import, so here is how to get your official export. You can do it all on this iPhone.")
                    .foregroundStyle(.secondary)
            }

            Section("Get your export") {
                GuideStep(
                    number: 1,
                    icon: "gearshape",
                    title: "Ask for your data",
                    text: "Open the ChatGPT app or chatgpt.com and sign in. Tap your profile, then Settings > Data Controls > Export Data, and confirm."
                )
                ExportLinksRow()
                ReminderRow(reminder: model.reminder)
                GuideStep(
                    number: 2,
                    icon: "envelope.badge",
                    title: "Wait for the email",
                    text: "You get an email with a download link. It can take a few minutes or longer. The link stops working after about 24 hours."
                )
                GuideStep(
                    number: 3,
                    icon: "arrow.down.circle",
                    title: "Download the ZIP",
                    text: "Open the email on this iPhone and tap the download button. Safari saves the .zip file in Files > Downloads. Don't unzip it, the app does that."
                )
                GuideStep(
                    number: 4,
                    icon: "doc.badge.plus",
                    title: "Bring it here",
                    text: "Tap \"Choose export file\" below and pick the .zip. Or in Files, tap and hold the .zip, then Share > Data Ownership."
                )
            }

            Section {
                Label("The file is read only on this iPhone. The app deletes its copy right after the scan.", systemImage: "lock.fill")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Import your export")
        .safeAreaInset(edge: .bottom) {
            Button {
                showPicker = true
            } label: {
                Label("Choose export file", systemImage: "folder")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .padding()
            .background(.bar)
        }
        .fileImporter(isPresented: $showPicker, allowedContentTypes: [.zip, .json]) { result in
            if case .success(let url) = result {
                model.startScan(of: url)
            }
        }
    }
}

/// Buttons that hand the official pages to iOS (Safari, or the ChatGPT app if
/// it handles the link). The app itself makes no network request.
private struct ExportLinksRow: View {
    /// ChatGPT's settings, opened on Data controls when signed in. If the
    /// `#settings/...` part ever stops working, this still opens chatgpt.com.
    static let settingsURL = URL(string: "https://chatgpt.com/#settings/DataControls")!
    /// OpenAI's help article "Exporting your ChatGPT history and data".
    static let helpURL = URL(string: "https://help.openai.com/en/articles/7260999")!

    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Button {
                    openURL(Self.settingsURL)
                } label: {
                    Label("Open ChatGPT", systemImage: "arrow.up.forward.app")
                }
                .buttonStyle(.bordered)
                .accessibilityHint("Opens ChatGPT's data controls page outside this app")

                Button {
                    openURL(Self.helpURL)
                } label: {
                    Label("Official help", systemImage: "questionmark.circle")
                }
                .buttonStyle(.bordered)
                .accessibilityHint("Opens OpenAI's help page about exporting your data")
            }
            Text("Opens outside this app. Not affiliated with OpenAI, Anthropic or Google.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.leading, 54)
        .padding(.vertical, 2)
    }
}

/// Optional: a local notification to come back when the email may be there.
private struct ReminderRow: View {
    let reminder: ExportReminder
    @Environment(\.openURL) private var openURL

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            ZStack {
                Circle().fill(.orange.opacity(0.15))
                Image(systemName: "bell.badge").foregroundStyle(.orange)
            }
            .frame(width: 40, height: 40)

            VStack(alignment: .leading, spacing: 8) {
                switch reminder.state {
                case .none:
                    Text("Want a reminder?").font(.headline)
                    Text("Optional. The app can remind you to check your email, so you don't miss the 24-hour link.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Menu {
                        ForEach(ExportReminder.Delay.allCases) { delay in
                            Button(delay.rawValue) { Task { await reminder.schedule(delay) } }
                        }
                    } label: {
                        Label("Remind me", systemImage: "bell")
                    }
                    .buttonStyle(.bordered)
                case .scheduled(let date):
                    Text("Reminder set").font(.headline)
                    Text("We'll remind you \(date.formatted(.relative(presentation: .named))), at \(date.formatted(date: .omitted, time: .shortened)).")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Button("Cancel reminder", systemImage: "bell.slash", role: .destructive) {
                        reminder.cancel()
                    }
                    .buttonStyle(.bordered)
                case .denied:
                    Text("Notifications are off").font(.headline)
                    Text("To get a reminder, allow notifications for Data Ownership in Settings.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Button("Open Settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
        .padding(.vertical, 4)
    }
}

private struct GuideStep: View {
    let number: Int
    let icon: String
    let title: LocalizedStringKey
    let text: LocalizedStringKey

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            ZStack {
                Circle().fill(.tint.opacity(0.15))
                Image(systemName: icon).foregroundStyle(.tint)
            }
            .frame(width: 40, height: 40)
            VStack(alignment: .leading, spacing: 4) {
                Text("Step \(number): ").foregroundStyle(.secondary) + Text(title)
                Text(text)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .font(.headline)
        }
        .padding(.vertical, 4)
    }
}

#Preview {
    NavigationStack { ImportGuideView() }
        .environment(AppModel())
}
