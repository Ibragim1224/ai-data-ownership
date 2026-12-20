import ExportImportKit
import Foundation
import Observation

/// App state: which screen is shown and the running scan.
@MainActor
@Observable
final class AppModel {
    enum Screen {
        case importGuide
        case scanning
        case results(ScanSummary)
        case failed(String)

        /// For animations only.
        var id: Int {
            switch self {
            case .importGuide: 0
            case .scanning: 1
            case .results: 2
            case .failed: 3
            }
        }
    }

    private(set) var screen: Screen = .importGuide
    private(set) var progress: ScanProgress?
    /// The optional "check your email" reminder.
    let reminder = ExportReminder()
    private var scanTask: Task<Void, Never>?

    /// Unzips (if needed) and scans the picked file in the background.
    /// The temporary copy is deleted as soon as the scan ends.
    func startScan(of url: URL) {
        scanTask?.cancel()
        progress = nil
        screen = .scanning

        scanTask = Task.detached(priority: .userInitiated) { [weak self] in
            let result: Result<ScanSummary, Error>
            do {
                let imported = try ExportImporter.importExport(from: url)
                defer { imported.delete() }
                let summary = try ScanEngine.scan(conversationsAt: imported.conversationsURLs) { progress in
                    Task { @MainActor in self?.progress = progress }
                }
                result = .success(summary)
            } catch {
                result = .failure(error)
            }
            await self?.finish(with: result)
        }
    }

    func cancelScan() {
        scanTask?.cancel()
        scanTask = nil
        screen = .importGuide
    }

    /// "Delete everything": forget all results. Nothing else is stored.
    func deleteEverything() {
        reminder.cancel()
        scanTask?.cancel()
        scanTask = nil
        progress = nil
        screen = .importGuide
    }

    private func finish(with result: Result<ScanSummary, Error>) {
        // A cancelled scan already moved back to the import screen.
        guard case .scanning = screen else { return }
        switch result {
        case .success(let summary):
            // The export is here, so the email reminder isn't needed any more.
            reminder.cancel()
            screen = .results(summary)
        case .failure(is CancellationError):
            screen = .importGuide
        case .failure(let error as ImportError):
            screen = .failed(error.localizedDescription)
        case .failure(is ChatGPTExportParserError):
            screen = .failed("This doesn't look like a ChatGPT conversations file. Please pick the export ZIP you got by email.")
        case .failure:
            // Generic text on purpose: error details could include file names.
            screen = .failed("Something went wrong while reading the file. Please try again.")
        }
    }
}
