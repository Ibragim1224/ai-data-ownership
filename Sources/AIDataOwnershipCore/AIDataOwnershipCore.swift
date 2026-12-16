import Foundation

/// Entry point for the core library.
///
/// The real work lives in the sub-folders:
/// - `Models`: plain data types (conversations, messages, ...)
/// - `Parsers`: read export files (e.g. ChatGPT `conversations.json`)
/// - `Detectors`: find things in the parsed data
/// - `Report`: turn results into simple stats
///
/// Everything runs locally. This package contains no network code.
public enum AIDataOwnershipCore {
    /// Version of the core library.
    public static let version = "0.1.0"
}
