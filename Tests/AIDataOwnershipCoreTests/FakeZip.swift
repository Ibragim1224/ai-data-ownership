#if canImport(Compression)
import Compression
#endif
import Foundation
@testable import AIDataOwnershipCore

/// Builds small fake ZIP files in memory for tests (fake data only).
///
/// Each entry can lie about its sizes or checksum, be marked as a symlink,
/// or use ZIP64 fields, so the reader's safety checks can be tested without
/// real multi-GB files.
struct FakeZip {
    struct Entry {
        var path: String
        /// The bytes stored in the ZIP (raw deflate data when `method` is 8).
        var storedBytes: Data
        var method: UInt16 = 0
        var crc32: UInt32
        var uncompressedSize: UInt64
        var isSymlink = false
        var isEncrypted = false
        /// Write 0xFFFFFFFF sizes/offset plus a ZIP64 extra field.
        var zip64 = false

        /// A normal "stored" (uncompressed) entry.
        static func stored(_ path: String, _ text: String) -> Entry {
            stored(path, Data(text.utf8))
        }

        static func stored(_ path: String, _ data: Data) -> Entry {
            Entry(path: path, storedBytes: data, crc32: CRC32.checksum(data), uncompressedSize: UInt64(data.count))
        }

        /// A "deflate" entry whose compressed bytes are given as-is (may be fake).
        static func deflateRaw(_ path: String, compressed: Data, uncompressedSize: UInt64, crc32: UInt32 = 0) -> Entry {
            Entry(path: path, storedBytes: compressed, method: 8, crc32: crc32, uncompressedSize: uncompressedSize)
        }

        #if canImport(Compression)
        /// A real "deflate" entry, compressed with Apple's encoder (macOS only).
        static func deflated(_ path: String, _ data: Data) -> Entry {
            Entry(path: path, storedBytes: FakeZip.deflate(data), method: 8,
                  crc32: CRC32.checksum(data), uncompressedSize: UInt64(data.count))
        }
        #endif
    }

    var entries: [Entry]
    /// Write a ZIP64 end record even if not needed.
    var zip64EndRecord = false

    init(_ entries: [Entry], zip64EndRecord: Bool = false) {
        self.entries = entries
        self.zip64EndRecord = zip64EndRecord
    }

    func data() -> Data {
        var out = Data()
        var central = Data()
        for entry in entries {
            let offset = UInt64(out.count)
            let name = Data(entry.path.utf8)
            let flags: UInt16 = 0x800 | (entry.isEncrypted ? 0x1 : 0)
            let compressed = UInt64(entry.storedBytes.count)

            // Local file header.
            out.u32(0x0403_4B50); out.u16(entry.zip64 ? 45 : 20); out.u16(flags); out.u16(entry.method)
            out.u16(0); out.u16(0); out.u32(entry.crc32)
            out.u32(entry.zip64 ? 0xFFFF_FFFF : UInt32(compressed))
            out.u32(entry.zip64 ? 0xFFFF_FFFF : UInt32(truncatingIfNeeded: entry.uncompressedSize))
            out.u16(UInt16(name.count)); out.u16(0)
            out.append(name)
            out.append(entry.storedBytes)

            // Central directory record.
            var extra = Data()
            if entry.zip64 {
                extra.u16(0x0001); extra.u16(24)
                extra.u64(entry.uncompressedSize); extra.u64(compressed); extra.u64(offset)
            }
            // "Made by" Unix (3) so the mode bits in the external attributes count.
            let mode: UInt32 = entry.isSymlink ? 0o120777 : 0o100644
            central.u32(0x0201_4B50); central.u16(0x0300 | 45); central.u16(entry.zip64 ? 45 : 20)
            central.u16(flags); central.u16(entry.method); central.u16(0); central.u16(0)
            central.u32(entry.crc32)
            central.u32(entry.zip64 ? 0xFFFF_FFFF : UInt32(compressed))
            central.u32(entry.zip64 ? 0xFFFF_FFFF : UInt32(truncatingIfNeeded: entry.uncompressedSize))
            central.u16(UInt16(name.count)); central.u16(UInt16(extra.count)); central.u16(0)
            central.u16(0); central.u16(0); central.u32(mode << 16)
            central.u32(entry.zip64 ? 0xFFFF_FFFF : UInt32(offset))
            central.append(name)
            central.append(extra)
        }

        let directoryOffset = UInt64(out.count)
        out.append(central)
        let useZip64 = zip64EndRecord || entries.contains(where: \.zip64)
        if useZip64 {
            let recordOffset = UInt64(out.count)
            // ZIP64 end of central directory record (56 bytes).
            out.u32(0x0606_4B50); out.u64(44); out.u16(45); out.u16(45); out.u32(0); out.u32(0)
            out.u64(UInt64(entries.count)); out.u64(UInt64(entries.count))
            out.u64(UInt64(central.count)); out.u64(directoryOffset)
            // ZIP64 locator (20 bytes).
            out.u32(0x0706_4B50); out.u32(0); out.u64(recordOffset); out.u32(1)
        }
        // End of central directory record (22 bytes).
        out.u32(0x0605_4B50); out.u16(0); out.u16(0)
        out.u16(useZip64 ? 0xFFFF : UInt16(entries.count)); out.u16(useZip64 ? 0xFFFF : UInt16(entries.count))
        out.u32(useZip64 ? 0xFFFF_FFFF : UInt32(central.count))
        out.u32(useZip64 ? 0xFFFF_FFFF : UInt32(directoryOffset))
        out.u16(0)
        return out
    }

    /// Writes the ZIP to `folder` and returns its URL.
    func write(in folder: URL, name: String = "export.zip") throws -> URL {
        let url = folder.appendingPathComponent(name)
        try data().write(to: url)
        return url
    }

    #if canImport(Compression)
    /// Raw deflate (RFC 1951) with Apple's encoder, the format ZIP uses.
    static func deflate(_ data: Data) -> Data {
        let capacity = data.count + data.count / 2 + 1024
        var output = Data(count: capacity)
        let size = output.withUnsafeMutableBytes { out in
            data.withUnsafeBytes { input in
                compression_encode_buffer(
                    out.bindMemory(to: UInt8.self).baseAddress!, capacity,
                    input.bindMemory(to: UInt8.self).baseAddress!, data.count,
                    nil, COMPRESSION_ZLIB
                )
            }
        }
        precondition(size > 0, "deflate failed")
        return output.prefix(size)
    }
    #endif
}

private extension Data {
    // Little-endian writers.
    mutating func u16(_ value: UInt16) { append(UInt8(value & 0xFF)); append(UInt8(value >> 8)) }
    mutating func u32(_ value: UInt32) { u16(UInt16(value & 0xFFFF)); u16(UInt16(value >> 16)) }
    mutating func u64(_ value: UInt64) { u32(UInt32(value & 0xFFFF_FFFF)); u32(UInt32(value >> 32)) }
}

/// A fresh, empty temp folder for one test. Delete it with `removeItem` in a defer.
func makeZipTestFolder() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("zip-tests-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

/// Names of the files in `folder` (empty if the folder is missing).
func filesIn(_ folder: URL) -> [String] {
    ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted()
}
