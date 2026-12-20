import ExportImportKit
import SwiftUI

/// The iPhone app. Everything runs on the device: no network code,
/// no analytics, and no logging of anything from the user's export.
@main
struct AIDataOwnershipApp: App {
    @State private var model = AppModel()

    init() {
        // Delete unpacked exports left behind if the app was closed mid-scan.
        ExportZipReader.removeLeftovers()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                // Share > Open in app (from Files or Safari).
                .onOpenURL { url in
                    if url.isFileURL { model.startScan(of: url) }
                }
                .task { await model.reminder.refresh() }
        }
    }
}

/// Chooses the screen: welcome until the user agrees, then import -> scan -> results.
struct RootView: View {
    @Environment(AppModel.self) private var model
    @AppStorage("hasAgreedToPrivacyPromise") private var hasAgreed = false

    var body: some View {
        if !hasAgreed {
            WelcomeView { hasAgreed = true }
        } else {
            NavigationStack {
                switch model.screen {
                case .importGuide:
                    ImportGuideView()
                case .scanning:
                    ScanView()
                case .results(let summary):
                    ResultsView(summary: summary)
                case .failed(let message):
                    ImportFailedView(message: message)
                }
            }
            .animation(.default, value: model.screen.id)
        }
    }
}
