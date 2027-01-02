#if canImport(Compression)
import Compression
#endif
import Foundation

/// Errors thrown while reading a ZIP file.
///
/// The cases never carry file names or file contents, so an error can be
/// shown or logged without leaking anything from the user's export.
public enum ZipError: Error, Equatable, Sendable, CustomStringConvertible {
    /// The file is not a ZIP, or its table of contents is damaged.
    case notAZip
    /// No wanted file (for example `conversations.json`) is inside the ZIP.
    case entryNotFound
    /// The entry is password protected.
    case encrypted
    /// The entry uses a compression method other than "stored" or "deflate".
    case unsupportedCompression(UInt16)
    /// The data inside the ZIP is damaged (bad header, bad data, wrong size).
    case corrupted
    /// The unpacked bytes do not match the CRC-32 checksum stored in the ZIP.
    case badChecksum
    /// A file (or all wanted files together) is bigger than the size limit.
    case tooLarge
    /// A file unpacks to far more bytes than it takes in the ZIP: a "zip bomb".
    case compressionRatioTooHigh
    /// The ZIP lists more files than the limit allows.
    case tooManyEntries
    /// "Deflate" data needs Apple's Compression framework, which Linux doesn't have.
    case deflateNotSupportedOnThisPlatform

    /// Fixed text only: never includes names or contents from the ZIP.
    public var description: String {
        switch self {
        case .notAZip: "The file is not a ZIP or its table of contents is damaged."
        case .entryNotFound: "No conversation file was found in the ZIP."
        case .encrypted: "The ZIP entry is password protected."
        case .unsupportedCompression(let method): "Unsupported ZIP compression method \(method)."
        case .corrupted: "The ZIP data is damaged."
        case .badChecksum: "The unpacked data does not match its checksum (CRC-32)."
        case .tooLarge: "The file inside the ZIP is bigger than the size limit."
        case .compressionRatioTooHigh: "The ZIP entry unpacks to suspiciously much data (zip bomb)."
        case .tooManyEntries: "The ZIP lists too many files."
        case .deflateNotSupportedOnThisPlatform: "Deflate-compressed ZIP entries are not supported on this platform."
        }
    }
}

/// Safety limits for reading a ZIP. The defaults fit a real ChatGPT export.
public struct ZipLimits: Sendable, Equatable {
    /// Largest unpacked size of one file (default 2 GB).
    public var maxEntryBytes: UInt64
    /// Largest unpacked size of all extracted files together (default 5 GB).
    public var maxTotalBytes: UInt64
    /// Largest "unpacked size / packed size" ratio. Real deflate data tops out
    /// at about 1032:1, so anything above 1100:1 is a crafted zip bomb.
    public var maxCompressionRatio: UInt64
    /// Most files the ZIP may list (an export with images has a few thousand).
    public var maxEntryCount: UInt64

    public init(
        maxEntryBytes: UInt64 = 2 * 1024 * 1024 * 1024,
        maxTotalBytes: UInt64 = 5 * 1024 * 1024 * 1024,
        maxCompressionRatio: UInt64 = 1100,
        maxEntryCount: UInt64 = 100_000
    ) {
        self.maxEntryBytes = maxEntryBytes
        self.maxTotalBytes = maxTotalBytes
        self.maxCompressionRatio = maxCompressionRatio
        self.maxEntryCount = maxEntryCount
    }

    public static let `default` = ZipLimits()
}

/// A small ZIP reader: lists the files in a ZIP and unpacks one at a time to disk.
///
/// It reads the ZIP format directly (iOS has no public unzip API) and reads in
/// 1 MB chunks, so big exports never sit in memory. Supports "stored" and
/// "deflate" entries and ZIP64 (files over 4 GB). Deflate uses Apple's
/// Compression framework; on Linux only stored entries can be unpacked and
/// deflate entries throw `ZipError.deflateNotSupportedOnThisPlatform`.
///
/// For ChatGPT exports, use `ExportZipReader`, which picks the conversation
/// files and adds the size limit for all files together.
public enum ZipExtractor {

    /// True when this platform can unpack "deflate" entries (Apple platforms).
    public static var supportsDeflate: Bool {
        #if canImport(Compression)
        true
        #else
        false
        #endif
    }

    /// One file listed in the ZIP's table of contents.
    public struct Entry: Sendable, Equatable {
        /// The path stored in the ZIP. Never used as a path on disk.
        public let path: String
        let method: UInt16
        let flags: UInt16
        let crc32: UInt32
        public let compressedSize: UInt64
        public let uncompressedSize: UInt64
        let localHeaderOffset: UInt64
        /// True when the ZIP marks the entry as a symbolic link (Unix ZIPs).
        public let isSymlink: Bool

        /// Folders end with "/" and hold no data.
        public var isDirectory: Bool { path.hasSuffix("/") }

        /// The last part of the path, e.g. "conversations.json".
        public var fileName: String {
            String(path.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last ?? "")
        }

        /// False for paths that could point outside a folder ("zip slip"):
        /// absolute paths, Windows drive letters, ".." parts, or NUL bytes.
        public var hasSafePath: Bool {
            guard !path.isEmpty, !path.contains("\0") else { return false }
            if path.hasPrefix("/") || path.hasPrefix("\\") { return false }
            if path.dropFirst().first == ":" { return false }  // "C:\..." or "C:/..."
            let parts = path.split(whereSeparator: { $0 == "/" || $0 == "\\" })
            return !parts.contains("..")
        }
    }

    /// Paths of all files in the ZIP (for tests; never logged).
    public static func entryPaths(in zipURL: URL) throws -> [String] {
        try entries(in: zipURL).map(\.path)
    }

    /// All entries listed in the ZIP's table of contents.
    public static func entries(in zipURL: URL, limits: ZipLimits = .default) throws -> [Entry] {
        let handle = try open(zipURL)
        defer { try? handle.close() }
        return try readCentralDirectory(handle, limits: limits)
    }

    /// Finds the file whose name (last path part) is `fileName`, unpacks it to
    /// `destination` and returns the number of bytes written.
    ///
    /// When several match, the one with the shortest path wins
    /// (`conversations.json` beats `backup/old/conversations.json`).
    /// macOS "__MACOSX" folders, unsafe paths and symlinks are skipped.
    /// On error, the half-written `destination` is deleted.
    @discardableResult
    public static func extract(
        fileNamed fileName: String,
        from zipURL: URL,
        to destination: URL,
        limits: ZipLimits = .default
    ) throws -> UInt64 {
        let handle = try open(zipURL)
        defer { try? handle.close() }

        let candidates = try readCentralDirectory(handle, limits: limits).filter { entry in
            isUsable(entry) && entry.fileName == fileName
        }
        guard let entry = candidates.min(by: { $0.path.count < $1.path.count }) else {
            throw ZipError.entryNotFound
        }
        var budget = limits.maxTotalBytes
        return try extract(entry, from: handle, to: destination, limits: limits, totalBudget: &budget)
    }

    /// True for normal files with a safe path (not folders, symlinks, or macOS metadata).
    static func isUsable(_ entry: Entry) -> Bool {
        !entry.isDirectory && !entry.isSymlink && entry.hasSafePath && !entry.path.hasPrefix("__MACOSX/")
    }

    /// Checks the limits that can be checked before unpacking anything.
    static func checkBeforeExtracting(_ entry: Entry, limits: ZipLimits) throws {
        if entry.flags & 0x1 != 0 { throw ZipError.encrypted }
        guard entry.method == 0 || entry.method == 8 else {
            throw ZipError.unsupportedCompression(entry.method)
        }
        if entry.uncompressedSize > limits.maxEntryBytes { throw ZipError.tooLarge }
        if entry.method == 8 {
            // Ratio check on the sizes the ZIP claims. A lying ZIP is caught
            // again while unpacking (see the byte counting in `extract`).
            if entry.uncompressedSize > max(entry.compressedSize, 1).multipliedSaturating(by: limits.maxCompressionRatio) {
                throw ZipError.compressionRatioTooHigh
            }
            if !supportsDeflate { throw ZipError.deflateNotSupportedOnThisPlatform }
        }
    }

    /// Unpacks one entry to `destination`, counting bytes as they are written.
    ///
    /// Stops at the first byte past the entry's stated size, the size limits,
    /// or the ratio limit. `totalBudget` is how many bytes may still be written
    /// in this import; it shrinks by the bytes written. Checks for task
    /// cancellation between chunks. On any error `destination` is deleted.
    static func extract(
        _ entry: Entry,
        from handle: FileHandle,
        to destination: URL,
        limits: ZipLimits,
        totalBudget: inout UInt64
    ) throws -> UInt64 {
        try checkBeforeExtracting(entry, limits: limits)
        if entry.uncompressedSize > totalBudget { throw ZipError.tooLarge }

        // The local header repeats the name and has its own "extra" length.
        try handle.seek(toOffset: entry.localHeaderOffset)
        let local = try read(handle, count: 30)
        guard local.u32(0) == 0x0403_4B50 else { throw ZipError.corrupted }
        let dataStart = entry.localHeaderOffset + 30 + UInt64(local.u16(26)) + UInt64(local.u16(28))
        try handle.seek(toOffset: dataStart)

        guard FileManager.default.createFile(atPath: destination.path, contents: nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        var finished = false
        // Delete the half-written file on every error, including cancellation.
        defer { if !finished { try? FileManager.default.removeItem(at: destination) } }
        let output = try FileHandle(forWritingTo: destination)
        defer { try? output.close() }

        let maxByRatio = max(entry.compressedSize, 1).multipliedSaturating(by: limits.maxCompressionRatio)
        let budget = totalBudget
        var crc = CRC32()
        var written: UInt64 = 0
        // Also after an error: some imports go on with the next file.
        defer { totalBudget -= min(written, budget) }
        let sink: (Data) throws -> Void = { chunk in
            written += UInt64(chunk.count)
            // Never trust the stated sizes: stop as soon as a limit is passed.
            if written > limits.maxEntryBytes || written > budget { throw ZipError.tooLarge }
            if written > maxByRatio { throw ZipError.compressionRatioTooHigh }
            if written > entry.uncompressedSize { throw ZipError.corrupted }
            crc.update(chunk)
            try output.write(contentsOf: chunk)
        }

        if entry.method == 0 {
            var remaining = entry.compressedSize
            while remaining > 0 {
                try Task.checkCancellation()
                let chunk = try read(handle, count: Int(min(remaining, UInt64(chunkSize))))
                try sink(chunk)
                remaining -= UInt64(chunk.count)
            }
        } else {
            try inflate(handle, compressedSize: entry.compressedSize, sink: sink)
        }

        guard written == entry.uncompressedSize else { throw ZipError.corrupted }
        guard crc.value == entry.crc32 else { throw ZipError.badChecksum }
        finished = true
        return written
    }

    // MARK: - Table of contents

    static let chunkSize = 1 << 20  // 1 MB

    static func open(_ zipURL: URL) throws -> FileHandle {
        do {
            return try FileHandle(forReadingFrom: zipURL)
        } catch {
            throw ZipError.notAZip
        }
    }

    static func readCentralDirectory(_ handle: FileHandle, limits: ZipLimits) throws -> [Entry] {
        let fileSize = try handle.seekToEnd()
        guard fileSize >= 22 else { throw ZipError.notAZip }

        // The "end of central directory" record is in the last 22 + 65535 bytes.
        let tailLength = min(fileSize, 22 + 65_535)
        try handle.seek(toOffset: fileSize - tailLength)
        let tail = try read(handle, count: Int(tailLength))
        guard let eocd = stride(from: tail.count - 22, through: 0, by: -1)
            .first(where: { tail.u32($0) == 0x0605_4B50 }) else {
            throw ZipError.notAZip
        }

        var entryCount = UInt64(tail.u16(eocd + 10))
        var directorySize = UInt64(tail.u32(eocd + 12))
        var directoryOffset = UInt64(tail.u32(eocd + 16))

        // ZIP64: the real values are in a separate record, found via a locator
        // just before the normal record.
        if entryCount == 0xFFFF || directorySize == 0xFFFF_FFFF || directoryOffset == 0xFFFF_FFFF {
            guard eocd >= 20, tail.u32(eocd - 20) == 0x0706_4B50 else { throw ZipError.notAZip }
            let recordOffset = tail.u64(eocd - 20 + 8)
            guard fileSize >= 56, recordOffset <= fileSize - 56 else { throw ZipError.notAZip }
            try handle.seek(toOffset: recordOffset)
            let record = try read(handle, count: 56)
            guard record.u32(0) == 0x0606_4B50 else { throw ZipError.notAZip }
            entryCount = record.u64(32)
            directorySize = record.u64(40)
            directoryOffset = record.u64(48)
        }

        if entryCount > limits.maxEntryCount { throw ZipError.tooManyEntries }
        // Each entry takes at least 46 bytes, so the stated count must fit.
        guard directoryOffset <= fileSize, directorySize <= fileSize - directoryOffset,
              directorySize <= 512 * 1024 * 1024, entryCount <= directorySize / 46 else {
            throw ZipError.notAZip
        }
        try handle.seek(toOffset: directoryOffset)
        let directory = try read(handle, count: Int(directorySize))

        var entries: [Entry] = []
        var position = 0
        for _ in 0..<entryCount {
            guard position + 46 <= directory.count, directory.u32(position) == 0x0201_4B50 else {
                throw ZipError.notAZip
            }
            let madeBy = directory.u16(position + 4)
            let flags = directory.u16(position + 8)
            let method = directory.u16(position + 10)
            let crc = directory.u32(position + 16)
            var compressed = UInt64(directory.u32(position + 20))
            var uncompressed = UInt64(directory.u32(position + 24))
            let nameLength = Int(directory.u16(position + 28))
            let extraLength = Int(directory.u16(position + 30))
            let commentLength = Int(directory.u16(position + 32))
            let externalAttributes = directory.u32(position + 38)
            var offset = UInt64(directory.u32(position + 42))

            let nameStart = position + 46
            let extraStart = nameStart + nameLength
            let extraEnd = extraStart + extraLength
            let next = extraEnd + commentLength
            guard next <= directory.count else { throw ZipError.notAZip }

            let nameBytes = directory.subdata(in: directory.startIndex + nameStart ..< directory.startIndex + extraStart)
            // Bit 11 = UTF-8 names. Older tools use CP437; ASCII names read the same either way.
            let path = String(data: nameBytes, encoding: flags & 0x800 != 0 ? .utf8 : .isoLatin1) ?? ""

            // ZIP64 extra field (id 0x0001) holds the sizes/offset that didn't fit.
            var extra = extraStart
            while extra + 4 <= extraEnd {
                let id = directory.u16(extra)
                let fieldEnd = extra + 4 + Int(directory.u16(extra + 2))
                guard fieldEnd <= extraEnd else { throw ZipError.notAZip }
                if id == 0x0001 {
                    var field = extra + 4
                    if uncompressed == 0xFFFF_FFFF, field + 8 <= fieldEnd { uncompressed = directory.u64(field); field += 8 }
                    if compressed == 0xFFFF_FFFF, field + 8 <= fieldEnd { compressed = directory.u64(field); field += 8 }
                    if offset == 0xFFFF_FFFF, field + 8 <= fieldEnd { offset = directory.u64(field) }
                }
                extra = fieldEnd
            }

            // Made on Unix (high byte 3): the top 16 bits are the file mode,
            // and mode type 0o120000 means "symbolic link".
            let isSymlink = madeBy >> 8 == 3 && (externalAttributes >> 16) & 0o170000 == 0o120000

            entries.append(Entry(
                path: path, method: method, flags: flags, crc32: crc,
                compressedSize: compressed, uncompressedSize: uncompressed,
                localHeaderOffset: offset, isSymlink: isSymlink
            ))
            position = next
        }
        return entries
    }

    // MARK: - Deflate

    #if canImport(Compression)
    /// Streams raw deflate data from `handle` through Apple's decoder into `sink`.
    private static func inflate(_ handle: FileHandle, compressedSize: UInt64, sink: (Data) throws -> Void) throws {
        var stream = compression_stream(
            dst_ptr: UnsafeMutablePointer<UInt8>(bitPattern: 1)!, dst_size: 0,
            src_ptr: UnsafePointer<UInt8>(bitPattern: 1)!, src_size: 0, state: nil
        )
        // COMPRESSION_ZLIB = raw deflate (RFC 1951), exactly what ZIP uses.
        guard compression_stream_init(&stream, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB) == COMPRESSION_STATUS_OK else {
            throw ZipError.corrupted
        }
        defer { compression_stream_destroy(&stream) }

        let inputBuffer = UnsafeMutablePointer<UInt8>.allocate(capacity: chunkSize)
        let outputBuffer = UnsafeMutablePointer<UInt8>.allocate(capacity: chunkSize)
        defer {
            inputBuffer.deallocate()
            outputBuffer.deallocate()
        }

        var remaining = compressedSize
        stream.src_ptr = UnsafePointer(inputBuffer)
        stream.src_size = 0
        while true {
            try Task.checkCancellation()
            // Refill the input when the decoder has used all of it.
            if stream.src_size == 0 && remaining > 0 {
                let chunk = try read(handle, count: Int(min(remaining, UInt64(chunkSize))))
                chunk.copyBytes(to: inputBuffer, count: chunk.count)
                remaining -= UInt64(chunk.count)
                stream.src_ptr = UnsafePointer(inputBuffer)
                stream.src_size = chunk.count
            }
            stream.dst_ptr = outputBuffer
            stream.dst_size = chunkSize
            let flags = remaining == 0 ? Int32(COMPRESSION_STREAM_FINALIZE.rawValue) : 0
            let status = compression_stream_process(&stream, flags)
            let produced = chunkSize - stream.dst_size
            if produced > 0 { try sink(Data(bytes: outputBuffer, count: produced)) }

            if status == COMPRESSION_STATUS_END { return }
            guard status == COMPRESSION_STATUS_OK else { throw ZipError.corrupted }
            // All input given and no progress: the data ends too early.
            if remaining == 0 && stream.src_size == 0 && produced == 0 { throw ZipError.corrupted }
        }
    }
    #else
    /// Linux has no Compression framework. `checkBeforeExtracting` already
    /// rejects deflate entries; this is a second guard.
    private static func inflate(_ handle: FileHandle, compressedSize: UInt64, sink: (Data) throws -> Void) throws {
        throw ZipError.deflateNotSupportedOnThisPlatform
    }
    #endif

    private static func read(_ handle: FileHandle, count: Int) throws -> Data {
        guard count > 0 else { return Data() }
        #if canImport(ObjectiveC)
        // Without the pool every piece of a big file stays in memory until the import ends.
        let data = try autoreleasepool { try handle.read(upToCount: count) }
        #else
        let data = try handle.read(upToCount: count)
        #endif
        guard let data, data.count == count else { throw ZipError.corrupted }
        return data
    }
}

// MARK: - Helpers

/// Standard CRC-32 (the checksum ZIP stores for every file).
struct CRC32 {
    private static let table: [UInt32] = (0..<256).map { index in
        var c = UInt32(index)
        for _ in 0..<8 { c = (c & 1) != 0 ? 0xEDB8_8320 ^ (c >> 1) : c >> 1 }
        return c
    }

    private var crc: UInt32 = 0xFFFF_FFFF

    mutating func update(_ data: Data) {
        var c = crc
        data.withUnsafeBytes { bytes in
            for byte in bytes { c = Self.table[Int((c ^ UInt32(byte)) & 0xFF)] ^ (c >> 8) }
        }
        crc = c
    }

    var value: UInt32 { crc ^ 0xFFFF_FFFF }

    /// CRC-32 of a whole buffer (tests use it to build fake ZIPs).
    static func checksum(_ data: Data) -> UInt32 {
        var crc = CRC32()
        crc.update(data)
        return crc.value
    }
}

private extension UInt64 {
    /// Multiplies, but returns UInt64.max instead of overflowing.
    func multipliedSaturating(by other: UInt64) -> UInt64 {
        let result = multipliedReportingOverflow(by: other)
        return result.overflow ? .max : result.partialValue
    }
}

private extension Data {
    // Little-endian readers. Offsets are relative to the start of the data.
    func u16(_ offset: Int) -> UInt16 {
        let i = startIndex + offset
        return UInt16(self[i]) | UInt16(self[i + 1]) << 8
    }

    func u32(_ offset: Int) -> UInt32 {
        UInt32(u16(offset)) | UInt32(u16(offset + 2)) << 16
    }

    func u64(_ offset: Int) -> UInt64 {
        UInt64(u32(offset)) | UInt64(u32(offset + 4)) << 32
    }
}
