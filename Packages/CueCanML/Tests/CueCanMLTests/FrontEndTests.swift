// Copyright (c) 2026 Jelled Media, LLC.
// Source-available (CueCan Source-Available License, see LICENSE): not open source; no reuse in other products.

import Foundation
import Testing

@testable import CueCanML

/// Fixtures written by `Parity/make_fixtures.py` from F5-TTS's own Python.
enum Fixtures {
    static func url(_ name: String) throws -> URL {
        try #require(Bundle.module.url(forResource: "Fixtures/\(name)", withExtension: nil))
    }

    static func floats(_ name: String) throws -> [Float] {
        let data = try Data(contentsOf: url(name))
        return data.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
    }
}

@Suite struct MelSpectrogramTests {
    @Test func filtersMatchTorchaudio() throws {
        let expected = try Fixtures.floats("mel-filters.f32")
        let filters = MelSpectrogram().filters
        #expect(filters.count == 513 && filters[0].count == 100)
        let worst = zip(filters.flatMap { $0 }, expected).map { abs($0 - $1) }.max() ?? .infinity
        // torchaudio builds them in float32 and these are built in double: measured worst 7.0e-6.
        #expect(worst < 2e-5, "worst \(worst)")
    }

    @Test func logMelMatchesF5() throws {
        let input = try Fixtures.floats("mel-input.f32")
        let expected = try Fixtures.floats("mel-expected.f32")
        let frames = try MelSpectrogram()(input)
        #expect(frames.count == MelSpectrogram.frameCount(sampleCount: input.count))
        #expect(frames.count * 100 == expected.count)
        let worst = zip(frames.flatMap { $0 }, expected).map { abs($0 - $1) }.max() ?? .infinity
        // Log-mel values here run from about −11.5 to 4; float32 FFTs in two libraries differ in the last bits.
        #expect(worst < 1e-3)
    }

    @Test func refusesAudioShorterThanHalfAWindow() {
        #expect(throws: CueCanMLError.self) { try MelSpectrogram()([Float](repeating: 0, count: 100)) }
    }

    @Test func periodicHannOverlapAddsToAConstant() {
        let w = MelSpectrogram.periodicHann(1024)
        let sums = (0 ..< 256).map { i in (0 ..< 4).map { w[i + 256 * $0] * w[i + 256 * $0] }.reduce(0, +) }
        #expect(sums.allSatisfy { abs($0 - 1.5) < 1e-5 })
    }
}

@Suite struct VocabularyTests {
    struct Case: Decodable {
        var text: String
        var tokens: [Int32]
    }

    struct File: Decodable {
        var vocabSize: Int
        var cases: [Case]
    }

    @Test func baseVocabularyTokenizesLikeF5() throws {
        let file = try JSONDecoder().decode(File.self, from: Data(contentsOf: Fixtures.url("tokens.json")))
        let vocabulary = try Vocabulary.base()
        #expect(vocabulary.count == file.vocabSize)
        for item in file.cases {
            #expect(vocabulary.encode(item.text) == item.tokens, "\(item.text)")
        }
    }

    @Test func readsLinesTheWayPythonDoes() throws {
        // Universal newlines, and a last line without a newline loses its last character, as `char[:-1]` does.
        let vocabulary = try Vocabulary(data: Data(" \r\na\rb\nc\r\nxy".utf8))
        #expect(vocabulary.tokens == [" ": 0, "a": 1, "b": 2, "c": 3, "x": 4])
        #expect(vocabulary.encode("cab?") == [3, 1, 2, 0])
    }

    @Test func aRepeatedEntryKeepsItsLastLine() throws {
        let vocabulary = try Vocabulary(data: Data(" \na\na\nb\n".utf8))
        #expect(vocabulary.tokens["a"] == 2)
        #expect(vocabulary.count == 3)
    }

    @Test func refusesAnEmptyOrNonUTF8File() {
        #expect(throws: CueCanMLError.self) { try Vocabulary(data: Data()) }
        #expect(throws: CueCanMLError.self) { try Vocabulary(data: Data([0xFF, 0xFE, 0x0A])) }
    }
}

@Suite struct ScheduleTests {
    @Test func thirtyTwoStepsAreEvenlySpacedThenSwayed() {
        let t = Infiller.times(steps: 32, sway: -1)
        #expect(t.count == 33)
        #expect(t.first == 0 && abs((t.last ?? 0) - 1) < 1e-6)
        // With a sway of −1 the times are 1 − cos(πt/2).
        #expect(abs(t[16] - (1 - cos(Float.pi / 4))) < 1e-6)
    }

    @Test func sixteenStepsUseF5sPrunedSchedule() {
        let t = Infiller.times(steps: 16, sway: 0)
        #expect(t == [0, 1, 2, 3, 4, 5, 6, 7, 8, 10, 12, 14, 16, 20, 24, 28, 32].map { Float($0) / 32 })
    }
}

@Suite struct WAVTests {
    @Test func floatRoundTrip() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "out.wav")
        let samples: [Float] = (0 ..< 1000).map { sin(Float($0) / 10) * 0.5 }
        try WAVFiles.writeMonoFloat(samples, sampleRate: 24_000, to: url)
        #expect(try WAVFiles.readMono(url, sampleRate: 24_000) == samples)
        #expect(throws: CueCanMLError.self) { try WAVFiles.readMono(url, sampleRate: 48_000) }
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        #expect(leftovers == ["out.wav"])
    }

    @Test func readsSixteenBitPCM() throws {
        var data = Data()
        func add(_ s: String) { data.append(contentsOf: Array(s.utf8)) }
        func add32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { data.append(contentsOf: $0) } }
        func add16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { data.append(contentsOf: $0) } }
        add("RIFF"); add32(36 + 4); add("WAVE")
        add("fmt "); add32(16); add16(1); add16(1); add32(24_000); add32(48_000); add16(2); add16(16)
        add("data"); add32(4); add16(16_384); add16(UInt16(bitPattern: -32_768))
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: url) }
        try data.write(to: url)
        #expect(try WAVFiles.readMono(url, sampleRate: 24_000) == [0.5, -1])
    }
}
