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
