import Compression
import Foundation

/// Errors thrown while reading a ZIP file.
public enum ZipError: Error, Equatable, Sendable {
    /// The file is not a ZIP, or its table of contents is damaged.
    case notAZip
    /// No file with the wanted name is inside the ZIP.
    case entryNotFound
    /// The entry is password protected.
    case encrypted
    /// The entry uses a compression method other than "stored" or "deflate".
    case unsupportedCompression(UInt16)
    /// The data inside the ZIP is damaged (bad header, bad data or bad checksum).
    case corrupted
    /// Unpacking would produce more bytes than allowed (protects against "zip bombs").
    case tooLarge
}

/// A tiny ZIP reader: finds one file inside a ZIP and unpacks it to disk.
///
/// iOS has no public unzip API, so this reads the ZIP format directly and uses
/// Apple's Compression framework for the "deflate" data. It runs fully on the
/// device and reads the ZIP in chunks, so big exports don't fill the memory.
/// Supports stored and deflate entries and ZIP64 (files over 4 GB).
public enum ZipExtractor {

    /// One file listed in the ZIP's table of contents.
    struct Entry {
        let path: String
        let method: UInt16
        let flags: UInt16
        let crc32: UInt32
        let compressedSize: UInt64
        let uncompressedSize: UInt64
        let localHeaderOffset: UInt64
    }

    /// Paths of all files in the ZIP (for tests and error messages; never logged).
    public static func entryPaths(in zipURL: URL) throws -> [String] {
        let handle = try FileHandle(forReadingFrom: zipURL)
        defer { try? handle.close() }
        return try readCentralDirectory(handle).map(\.path)
    }

    /// Finds the first file whose name (last path part) is `fileName`,
    /// unpacks it to `destination` and returns the number of bytes written.
    ///
    /// When several match, the one with the shortest path wins
    /// (`conversations.json` beats `backup/old/conversations.json`).
    /// macOS "__MACOSX" metadata folders are ignored.
    @discardableResult
    public static func extract(
        fileNamed fileName: String,
        from zipURL: URL,
        to destination: URL,
        maxUncompressedBytes: UInt64 = 4 * 1024 * 1024 * 1024
    ) throws -> UInt64 {
        let handle = try FileHandle(forReadingFrom: zipURL)
        defer { try? handle.close() }

        let candidates = try readCentralDirectory(handle).filter { entry in
            !entry.path.hasPrefix("__MACOSX/")
                && !entry.path.hasSuffix("/")
                && (entry.path as NSString).lastPathComponent == fileName
        }
        guard let entry = candidates.min(by: { $0.path.count < $1.path.count }) else {
            throw ZipError.entryNotFound
        }
        if entry.flags & 0x1 != 0 { throw ZipError.encrypted }
        guard entry.method == 0 || entry.method == 8 else {
            throw ZipError.unsupportedCompression(entry.method)
        }
        if entry.uncompressedSize > maxUncompressedBytes { throw ZipError.tooLarge }

        // The local header repeats the name and has its own "extra" length.
        try handle.seek(toOffset: entry.localHeaderOffset)
        let local = try read(handle, count: 30)
        guard local.u32(0) == 0x0403_4B50 else { throw ZipError.corrupted }
        let dataStart = entry.localHeaderOffset + 30 + UInt64(local.u16(26)) + UInt64(local.u16(28))
        try handle.seek(toOffset: dataStart)

        FileManager.default.createFile(atPath: destination.path, contents: nil)
        let output = try FileHandle(forWritingTo: destination)
        defer { try? output.close() }

        var crc = CRC32()
        var written: UInt64 = 0
        let sink: (Data) throws -> Void = { chunk in
            written += UInt64(chunk.count)
            if written > maxUncompressedBytes { throw ZipError.tooLarge }
            crc.update(chunk)
            try output.write(contentsOf: chunk)
        }

        if entry.method == 0 {
            var remaining = entry.compressedSize
            while remaining > 0 {
                let chunk = try read(handle, count: Int(min(remaining, UInt64(chunkSize))))
                try sink(chunk)
                remaining -= UInt64(chunk.count)
            }
        } else {
            try inflate(handle, compressedSize: entry.compressedSize, sink: sink)
        }

        guard written == entry.uncompressedSize, crc.value == entry.crc32 else {
            throw ZipError.corrupted
        }
        return written
    }

    // MARK: - Table of contents

    private static let chunkSize = 1 << 20  // 1 MB

    static func readCentralDirectory(_ handle: FileHandle) throws -> [Entry] {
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
            try handle.seek(toOffset: tail.u64(eocd - 20 + 8))
            let record = try read(handle, count: 56)
            guard record.u32(0) == 0x0606_4B50 else { throw ZipError.notAZip }
            entryCount = record.u64(32)
            directorySize = record.u64(40)
            directoryOffset = record.u64(48)
        }

        guard directoryOffset + directorySize <= fileSize, directorySize <= 512 * 1024 * 1024 else {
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
            let flags = directory.u16(position + 8)
            let method = directory.u16(position + 10)
            let crc = directory.u32(position + 16)
            var compressed = UInt64(directory.u32(position + 20))
            var uncompressed = UInt64(directory.u32(position + 24))
            let nameLength = Int(directory.u16(position + 28))
            let extraLength = Int(directory.u16(position + 30))
            let commentLength = Int(directory.u16(position + 32))
            var offset = UInt64(directory.u32(position + 42))

            let nameStart = position + 46
            let extraStart = nameStart + nameLength
            let next = extraStart + extraLength + commentLength
            guard next <= directory.count else { throw ZipError.notAZip }

            let nameBytes = directory.subdata(in: directory.startIndex + nameStart ..< directory.startIndex + extraStart)
            // Bit 11 = UTF-8 names. Older tools use CP437; ASCII names read the same either way.
            let path = String(data: nameBytes, encoding: flags & 0x800 != 0 ? .utf8 : .isoLatin1) ?? ""

            // ZIP64 extra field (id 0x0001) holds the sizes/offset that didn't fit.
            var extra = extraStart
            while extra + 4 <= extraStart + extraLength {
                let id = directory.u16(extra)
                let size = Int(directory.u16(extra + 2))
                if id == 0x0001 {
                    var field = extra + 4
                    if uncompressed == 0xFFFF_FFFF { uncompressed = directory.u64(field); field += 8 }
                    if compressed == 0xFFFF_FFFF { compressed = directory.u64(field); field += 8 }
                    if offset == 0xFFFF_FFFF { offset = directory.u64(field) }
                }
                extra += 4 + size
            }

            entries.append(Entry(
                path: path, method: method, flags: flags, crc32: crc,
                compressedSize: compressed, uncompressedSize: uncompressed, localHeaderOffset: offset
            ))
            position = next
        }
        return entries
    }

    // MARK: - Deflate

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

    private static func read(_ handle: FileHandle, count: Int) throws -> Data {
        guard count > 0 else { return Data() }
        guard let data = try handle.read(upToCount: count), data.count == count else {
            throw ZipError.corrupted
        }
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
