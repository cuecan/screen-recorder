// Copyright (c) 2026 Jelled Media, LLC.
// Source-available (CueCan Source-Available License, see LICENSE): not open source; no reuse in other products.

import AudioKit
import Foundation
import Testing
@testable import ProcessingKit
@testable import ProjectKit

/// The real model on a real cut, off unless asked for: `CUECAN_SMOOTH_E2E` names a folder to write the plain
/// and smoothed joins into, for the ear. It takes the bake-off's c01 (docs/audio-cut-smoothing-bakeoff-findings.md)
/// from `~/bakeoff-eval/cut-smoothing/work/cuts.json`, and the helper and weights from `CUECAN_ML` and
/// `CUECAN_SMOOTH_CUT_MODEL` or where CueCan looks for them. It checks the plumbing, never the sound.
@Suite struct SmoothJoinRealModelTests {
    struct Cuts: Decodable {
        struct Cut: Decodable {
            struct Side: Decodable { var clean: String }
            struct Word: Decodable { var text: String; var sourceStart: Double; var sourceEnd: Double }
            var id: String
            var a: Side
            var cutOut: Double
            var cutIn: Double
            var windowStartA: Double
            var windowEndB: Double
            var words: [Word]
        }
        var cuts: [Cut]
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["CUECAN_SMOOTH_E2E"] != nil), arguments: SmoothJoinSeam.allCases)
    func theRealModelMakesASeamForARealCut(seam length: SmoothJoinSeam) async throws {
        let out = URL(filePath: try #require(ProcessInfo.processInfo.environment["CUECAN_SMOOTH_E2E"]), directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let cutsURL = URL(filePath: NSHomeDirectory()).appending(path: "bakeoff-eval/cut-smoothing/work/cuts.json")
        let cut = try #require(try JSONDecoder().decode(Cuts.self, from: Data(contentsOf: cutsURL)).cuts.first { $0.id == "c01" })

        let folder = try ProjectFolder.create(at: FileManager.default.temporaryDirectory.appending(path: "cuecan-smooth-e2e-\(UUID())"), title: "c01")
        defer { try? FileManager.default.removeItem(at: folder.url) }
        let voice = folder.url.appending(path: "recordings/voice.wav")
        try FileManager.default.copyItem(at: URL(filePath: cut.a.clean), to: voice)
        let duration = try await AudioFileReader.readMono(voice).duration
        let project = try folder.updateProject {
            $0.addSource(name: "c01", origin: .recorded, tracks: [
                SourceTrack(kind: .microphone, file: .inProject("recordings/voice.wav"),
                            media: MediaInfo(duration: duration, audio: .init(sampleRate: 48_000, channels: 1, codec: "lpcm"))),
            ])
        }
        let source = try #require(project.sources.first).id
        _ = try folder.addTranscript(TranscriptDraft(engine: "bake-off", silenceDetector: "none", language: "en", audioDuration: duration,
                                                     items: cut.words.map { .word(.init(text: $0.text, start: $0.sourceStart, end: $0.sourceEnd)) }),
                                     for: source)
        try folder.updateEdit(author: .system("Test"), reason: "c01") { edit in
            edit.main = [Clip(id: ClipID(number: 1), source: source, sourceIn: cut.windowStartA, sourceOut: cut.cutOut),
                         Clip(id: ClipID(number: 2), source: source, sourceIn: cut.cutIn, sourceOut: cut.windowEndB)]
            edit.nextClipNumber = 3
            try edit.setSmoothJoin(length, for: ClipID(number: 2))
        }
        // The clean voice plays as recorded here, so the project mustn't clean it again.
        try folder.updateEdit(author: .system("Test"), reason: "No cleanup") {
            $0.audio.defaults = SourceAudioSettings(cleanup: CleanupSettings(mode: .off, amount: 0), voice: VoiceSettings(preset: .off, amount: 0))
        }

        let started = ContinuousClock.now
        let report = try await SmoothJoinProcessor(helper: .locate()).process(folder)
        let elapsed = ContinuousClock.now - started
        #expect(report.problem == nil, "\(report)")
        #expect(report.made == [ClipID(number: 2)])
        let model = try #require(folder.smoothCutModel())
        let edit = try folder.loadEdit()
        let join = try #require(SmoothJoinPlan.joins(project: try folder.loadProject(), edit: edit, transcripts: try folder.loadTranscripts(fixedBy: edit),
                                                     spellings: [:], primaryAudio: folder.primaryAudio(project: try folder.loadProject(), edit: edit),
                                                     folder: folder.url, model: model).joins.first)
        let seam = try await AudioFileReader.readMono(try #require(folder.existingBridgeURL(for: join.key))).samples
        #expect(seam.count == Int((join.bridgeRange.duration * 48_000).rounded()))

        // The plain window and the window with the seam crossfaded in, as the composition plays it.
        let plain = try await SmoothJoinProcessor.window(for: join)
        let rate = 48_000.0
        let start = Int(((join.cutInWindow + join.bridgeRange.start) * rate).rounded())
        let fade = Int((SmoothJoinPlan.crossfade * rate).rounded())
        var smoothed = plain
        for index in seam.indices where start + index < smoothed.count {
            let fromEnd = seam.count - 1 - index
            let weight = Float(min(1, Double(min(index, fromEnd)) / Double(fade)))
            smoothed[start + index] = smoothed[start + index] * (1 - weight) + seam[index] * weight
        }
        try AudioFileWriter.writeWAV(AudioSamples(samples: plain, sampleRate: rate), to: out.appending(path: "c01-plain.wav"), encoding: .int24)
        try AudioFileWriter.writeWAV(AudioSamples(samples: smoothed, sampleRate: rate), to: out.appending(path: "c01-smooth-cut-\(length.rawValue).wav"), encoding: .int24)
        try Data("""
            weightsVersion \(model.weightsVersion), steps \(model.steps), cfg \(model.cfgStrength), sway \(model.swayCoef)
            seam: \(length.rawValue), span: \(join.spanRelativeToCut.start) .. \(join.spanRelativeToCut.end)
            text: \(join.text)
            processor seconds, helper start included: \(elapsed.components.seconds)
            """.utf8).write(to: out.appending(path: "c01-run-\(length.rawValue).txt"))
    }
}
