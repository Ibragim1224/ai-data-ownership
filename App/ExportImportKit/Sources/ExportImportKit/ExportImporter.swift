import Foundation

/// Errors shown to the user when an import fails. Messages never include file contents.
public enum ImportError: Error, Equatable, Sendable, LocalizedError {
    /// The ZIP has no `conversations.json` inside.
    case noConversationsFile
    /// The file is neither a ZIP nor a JSON file.
    case unsupportedFile
    /// The ZIP could not be read.
    case unreadableZip(ZipError)
    /// The app was not allowed to open the file.
    case accessDenied

    public var errorDescription: String? {
        switch self {
        case .noConversationsFile:
            "This ZIP has no conversations.json inside. Please pick the export ZIP you got by email."
        case .unsupportedFile:
            "Please pick the export .zip file (or conversations.json)."
        case .unreadableZip(.tooLarge):
            "This export is too big to open on this device."
        case .unreadableZip(.encrypted):
            "This ZIP is password protected. Please pick the original export file."
        case .unreadableZip:
            "The ZIP file looks damaged. Try downloading the export again."
        case .accessDenied:
            "The app could not open this file. Please try picking it again."
        }
    }
}

/// A `conversations.json` ready to scan, in the app's private temporary folder.
///
/// Call `delete()` when done (the scan does it for you). The copy never leaves
/// the device and is not backed up.
public struct ImportedExport: Sendable {
    public let conversationsURL: URL
    let workFolder: URL

    public func delete() {
        try? FileManager.default.removeItem(at: workFolder)
    }
}

/// Turns the file the user picked (ZIP or JSON) into a local `conversations.json`.
public enum ExportImporter {

    /// Copies or unzips `pickedURL` into a fresh private temporary folder.
    ///
    /// `pickedURL` may be a security-scoped URL from the file picker; access is
    /// started and stopped here.
    public static func importExport(from pickedURL: URL, tempRoot: URL = FileManager.default.temporaryDirectory) throws -> ImportedExport {
        let scoped = pickedURL.startAccessingSecurityScopedResource()
        defer { if scoped { pickedURL.stopAccessingSecurityScopedResource() } }

        guard FileManager.default.isReadableFile(atPath: pickedURL.path) else {
            throw ImportError.accessDenied
        }

        let workFolder = tempRoot.appendingPathComponent("import-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: workFolder, withIntermediateDirectories: true)
        let destination = workFolder.appendingPathComponent("conversations.json")

        do {
            switch try fileKind(of: pickedURL) {
            case .zip:
                do {
                    try ZipExtractor.extract(fileNamed: "conversations.json", from: pickedURL, to: destination)
                } catch ZipError.entryNotFound {
                    throw ImportError.noConversationsFile
                } catch let error as ZipError {
                    throw ImportError.unreadableZip(error)
                }
            case .json:
                try FileManager.default.copyItem(at: pickedURL, to: destination)
            case .other:
                throw ImportError.unsupportedFile
            }
        } catch {
            try? FileManager.default.removeItem(at: workFolder)
            throw error
        }

        // Extra safety on a real phone: keep the copy encrypted while the phone
        // is locked, and out of iCloud/iTunes backups.
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var mutableFolder = workFolder
        try? mutableFolder.setResourceValues(values)
        #if os(iOS)
        try? FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: destination.path)
        #endif

        return ImportedExport(conversationsURL: destination, workFolder: workFolder)
    }

    enum FileKind { case zip, json, other }

    /// Looks at the first bytes, not the file name (names can be wrong).
    static func fileKind(of url: URL) throws -> FileKind {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let head = try handle.read(upToCount: 64) ?? Data()
        if head.starts(with: [0x50, 0x4B, 0x03, 0x04]) || head.starts(with: [0x50, 0x4B, 0x05, 0x06]) {
            return .zip
        }
        // JSON: first non-space character is "[" or "{" (an optional UTF-8 BOM is fine).
        let firstByte = head.drop(while: { [0x20, 0x09, 0x0A, 0x0D, 0xEF, 0xBB, 0xBF].contains($0) }).first
        if firstByte == UInt8(ascii: "[") || firstByte == UInt8(ascii: "{") {
            return .json
        }
        return .other
    }
}
