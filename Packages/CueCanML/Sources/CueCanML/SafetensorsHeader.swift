// Copyright (c) 2026 Jelled Media, LLC.
// Source-available (CueCan Source-Available License, see LICENSE): not open source; no reuse in other products.

import Foundation

/// The table at the front of a `.safetensors` file: each tensor's type, shape and where its bytes are.
/// Read without loading any weights, so a folder can be checked quickly.
public struct SafetensorsHeader: Sendable {
    /// One tensor's entry.
    public struct Entry: Sendable, Equatable {
        public var dtype: String
        public var shape: [Int]
        public var byteRange: Range<Int>
    }

    public let entries: [String: Entry]
    public let metadata: [String: String]

    public init(entries: [String: Entry], metadata: [String: String] = [:]) {
        self.entries = entries
        self.metadata = metadata
    }

    /// Reads the header of the file at `url`, and checks that every tensor's bytes are inside the file.
    public init(contentsOf url: URL) throws {
        let damaged = CueCanMLError("\(url.lastPathComponent) is damaged or isn't a safetensors file.")
        guard let handle = try? FileHandle(forReadingFrom: url) else {
            throw CueCanMLError("\(url.lastPathComponent) can't be opened.")
        }
        defer { try? handle.close() }
        let fileSize = (try? handle.seekToEnd()).map(Int.init) ?? 0
        try? handle.seek(toOffset: 0)
        guard let lengthBytes = try? handle.read(upToCount: 8), lengthBytes.count == 8 else { throw damaged }
        let length = lengthBytes.withUnsafeBytes { Int(UInt64(littleEndian: $0.loadUnaligned(as: UInt64.self))) }
        guard length > 1, length <= 100_000_000, 8 + length <= fileSize,
            let json = try? handle.read(upToCount: length), json.count == length,
            let object = try? JSONSerialization.jsonObject(with: json) as? [String: Any]
        else { throw damaged }

        let dataSize = fileSize - 8 - length
        var entries: [String: Entry] = [:]
        var metadata: [String: String] = [:]
        for (name, value) in object {
            if name == "__metadata__" {
                for (key, item) in value as? [String: Any] ?? [:] {
                    if let text = item as? String { metadata[key] = text }
                }
                continue
            }
            guard let info = value as? [String: Any], let dtype = info["dtype"] as? String,
                let shape = info["shape"] as? [Int], let offsets = info["data_offsets"] as? [Int],
                offsets.count == 2, offsets[0] >= 0, offsets[0] <= offsets[1], offsets[1] <= dataSize
            else { throw damaged }
            entries[name] = Entry(dtype: dtype, shape: shape, byteRange: offsets[0] ..< offsets[1])
        }
        self.init(entries: entries, metadata: metadata)
    }
}
