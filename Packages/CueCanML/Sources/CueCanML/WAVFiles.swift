// Copyright (c) 2026 Jelled Media, LLC.
// Source-available (CueCan Source-Available License, see LICENSE): not open source; no reuse in other products.

import Foundation

/// Reading and writing the mono WAV files a job names.
///
/// A small RIFF reader of its own: `AVAudioFile.read(into:)` returned fewer frames than the file holds for
/// some float WAVs written by Python's soundfile (measured: 183,276 of 184,200), which would shift every mel
/// frame after the gap.
public enum WAVFiles {
    /// The samples of a mono WAV file at `sampleRate`, as floats. Reads 16, 24 and 32-bit integer PCM and
    /// 32 and 64-bit float, plain or `WAVE_FORMAT_EXTENSIBLE`.
    public static func readMono(_ url: URL, sampleRate: Int) throws -> [Float] {
        let name = url.lastPathComponent
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw CueCanMLError("The audio file \(name) doesn't exist.")
        }
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else {
            throw CueCanMLError("The audio file \(name) can't be read.")
        }
        let notWAV = CueCanMLError("The audio file \(name) isn't a WAV file.")
        guard data.count >= 12, data.ascii(0, 4) == "RIFF", data.ascii(8, 4) == "WAVE" else { throw notWAV }

        var format: (tag: Int, channels: Int, rate: Int, bits: Int)?
        var samples: Range<Int>?
        var offset = 12
        while offset + 8 <= data.count {
            let id = data.ascii(offset, 4)
            let size = Int(data.uint32(offset + 4))
            let body = offset + 8
            if id == "fmt " {
                guard size >= 16, body + 16 <= data.count else { throw notWAV }
                var tag = Int(data.uint16(body))
                if tag == 0xFFFE, size >= 40, body + 26 <= data.count { tag = Int(data.uint16(body + 24)) }
                format = (tag, Int(data.uint16(body + 2)), Int(data.uint32(body + 4)), Int(data.uint16(body + 14)))
            } else if id == "data" {
                // A writer that never finished may leave the size unset; read to the end of the file then.
                samples = body ..< min(data.count, size == 0 || size == Int(UInt32.max) ? data.count : body + size)
                break
            }
            offset = body + size + (size & 1)
        }
        guard let format, let samples else { throw notWAV }
        guard format.rate == sampleRate else {
            throw CueCanMLError("The audio is \(format.rate) Hz; Smooth cut needs \(sampleRate) Hz.")
        }
        guard format.channels == 1 else {
            throw CueCanMLError("The audio has \(format.channels) channels; Smooth cut needs mono.")
        }
        let width = format.bits / 8
        let count = samples.count / max(width, 1)
        guard count > 0 else { throw CueCanMLError("The audio file \(name) is empty.") }
        var result = [Float](repeating: 0, count: count)
        let start = samples.lowerBound
        switch (format.tag, format.bits) {
        case (3, 32):
            for i in 0 ..< count { result[i] = Float(bitPattern: data.uint32(start + 4 * i)) }
        case (3, 64):
            for i in 0 ..< count { result[i] = Float(Double(bitPattern: data.uint64(start + 8 * i))) }
        case (1, 16):
            for i in 0 ..< count { result[i] = Float(Int16(bitPattern: data.uint16(start + 2 * i))) / 32_768 }
        case (1, 24):
            for i in 0 ..< count {
                let p = data.startIndex + start + 3 * i
                let raw = Int32(data[p]) | Int32(data[p + 1]) << 8 | Int32(Int8(bitPattern: data[p + 2])) << 16
                result[i] = Float(raw) / 8_388_608
            }
        case (1, 32):
            for i in 0 ..< count { result[i] = Float(Int32(bitPattern: data.uint32(start + 4 * i))) / 2_147_483_648 }
        default:
            throw CueCanMLError("The audio file \(name) is in a WAV format Smooth cut can't read.")
        }
        return result
    }

    /// Writes 32-bit float mono samples, to a hidden file beside `url` first and then into place, so a process
    /// stopped partway leaves no half-written file under the real name.
    public static func writeMonoFloat(_ samples: [Float], sampleRate: Int, to url: URL) throws {
        var data = Data()
        let bytes = samples.count * 4
        func append(_ text: String) { data.append(contentsOf: Array(text.utf8)) }
        func append32(_ value: Int) { withUnsafeBytes(of: UInt32(value).littleEndian) { data.append(contentsOf: $0) } }
        func append16(_ value: Int) { withUnsafeBytes(of: UInt16(value).littleEndian) { data.append(contentsOf: $0) } }
        append("RIFF"); append32(4 + 26 + 12 + 8 + bytes); append("WAVE")
        append("fmt "); append32(18); append16(3); append16(1); append32(sampleRate); append32(sampleRate * 4)
        append16(4); append16(32); append16(0)
        append("fact"); append32(4); append32(samples.count)
        append("data"); append32(bytes)
        samples.withUnsafeBufferPointer { buffer in
            for value in buffer { withUnsafeBytes(of: value.bitPattern.littleEndian) { data.append(contentsOf: $0) } }
        }

        let files = FileManager.default
        let folder = url.deletingLastPathComponent()
        let temporary = folder.appending(path: ".\(url.lastPathComponent).\(UUID().uuidString)")
        do {
            try files.createDirectory(at: folder, withIntermediateDirectories: true)
            try data.write(to: temporary)
            if files.fileExists(atPath: url.path) {
                _ = try files.replaceItemAt(url, withItemAt: temporary)
            } else {
                try files.moveItem(at: temporary, to: url)
            }
        } catch {
            try? files.removeItem(at: temporary)
            throw CueCanMLError("The output \(url.lastPathComponent) can't be written.")
        }
    }
}

extension Data {
    fileprivate func ascii(_ offset: Int, _ count: Int) -> String {
        guard offset + count <= self.count else { return "" }
        return String(decoding: self[startIndex + offset ..< startIndex + offset + count], as: UTF8.self)
    }

    fileprivate func uint16(_ offset: Int) -> UInt16 {
        UInt16(self[startIndex + offset]) | UInt16(self[startIndex + offset + 1]) << 8
    }

    fileprivate func uint32(_ offset: Int) -> UInt32 {
        UInt32(uint16(offset)) | UInt32(uint16(offset + 2)) << 16
    }

    fileprivate func uint64(_ offset: Int) -> UInt64 {
        UInt64(uint32(offset)) | UInt64(uint32(offset + 4)) << 32
    }
}
