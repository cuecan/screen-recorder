// Copyright (c) 2026 Jelled Media, LLC.
// Source-available (CueCan Source-Available License, see LICENSE): not open source; no reuse in other products.

import AudioKit
import Foundation
@testable import ProjectKit
import Testing
@testable import ProcessingKit

/// Making smoothed cuts' seams (docs/decisions.md, 102), without the model: a stand-in `cuecan-ml` hands back
/// each window unchanged, so the splice, the files and the bookkeeping can be checked. How a real seam sounds
/// is for the ear.
@Suite struct SmoothJoinProcessingTests {
    static let rate = 48_000.0

    // MARK: - The splice

    /// Speech-like noise: a seeded random walk through a few harmonics, so cross-correlation has one clear peak.
    /// Made once, 6 s long; a shorter one is its start.
    static func voice(seconds: Double) -> [Float] { Array(sixSeconds.prefix(Int(seconds * rate))) }

    private static let sixSeconds: [Float] = {
        let seconds = 6.0
        var generator = SeededGenerator(seed: 1)
        let count = Int(seconds * rate)
        var samples = [Float](repeating: 0, count: count)
        var phase = 0.0
        var frequency = 180.0
        for index in 0..<count {
            if index % 480 == 0 { frequency = min(260, max(120, frequency + Double.random(in: -15...15, using: &generator))) }
            phase += 2 * .pi * frequency / rate
            let noise = Double.random(in: -1...1, using: &generator)
            samples[index] = Float(0.2 * sin(phase) + 0.08 * sin(3 * phase) + 0.02 * noise)
        }
        return samples
    }()

    @Test func aGeneratedWindowThatMatchesGivesTheOriginalSeam() {
        let original = Self.voice(seconds: 4)
        let span = TimeRange(start: 1.85, end: 2.15)
        let result = SmoothJoinSplice.bridge(original: original, generated: original, span: span, rate: Self.rate)
        #expect(result.samples.count == Int((SmoothJoinSeam.standard.bridgeRange.duration * Self.rate).rounded()))
        #expect(result.lag == 0)
        #expect(abs(result.gainDB) < 1e-6)
        // The seam starts half a crossfade before the span.
        let start = Int(((span.start - SmoothJoinPlan.crossfade / 2) * Self.rate).rounded())
        #expect(result.samples == Array(original[start..<start + result.samples.count]))
    }

    @Test func itLinesUpAShiftedWindowAndMatchesItsLevel() {
        let original = Self.voice(seconds: 4)
        // The model's window 3 ms late and 6 dB quiet.
        let shift = 144
        let generated = Array(repeating: Float(0), count: shift) + original.dropLast(shift).map { $0 * 0.5 }
        let span = TimeRange(start: 1.85, end: 2.15)
        let result = SmoothJoinSplice.bridge(original: original, generated: generated, span: span, rate: Self.rate)
        #expect(result.lag == shift)
        #expect(abs(result.gainDB - 6.0206) < 0.01)
        let start = Int(((span.start - SmoothJoinPlan.crossfade / 2) * Self.rate).rounded())
        let expected = Array(original[start..<start + result.samples.count])
        let worst = zip(result.samples, expected).map { abs($0 - $1) }.max() ?? 1
        #expect(worst < 1e-5)
    }

    @Test func aShiftBeyondFiveMillisecondsIsntChased() {
        let original = Self.voice(seconds: 4)
        let generated = Array(repeating: Float(0), count: 480) + original.dropLast(480)
        let result = SmoothJoinSplice.bridge(original: original, generated: generated, span: TimeRange(start: 1.85, end: 2.15), rate: Self.rate)
        #expect(abs(result.lag) <= 240)
    }

    @Test func theSeamHasNoClickAtItsEdgesWhenItLinesUp() {
        // The seam goes in where the composition crossfades it with the real voice; when it lines up, the
        // largest step across either edge is no larger than the voice's own largest step.
        let original = Self.voice(seconds: 4)
        let result = SmoothJoinSplice.bridge(original: original, generated: original, span: TimeRange(start: 1.85, end: 2.15), rate: Self.rate)
        let start = Int(((1.85 - SmoothJoinPlan.crossfade / 2) * Self.rate).rounded())
        let spliced = Array(original[..<start]) + result.samples + Array(original[(start + result.samples.count)...])
        func largestStep(_ x: [Float]) -> Float { zip(x, x.dropFirst()).map { abs($1 - $0) }.max() ?? 0 }
        #expect(largestStep(spliced) <= largestStep(original) + 1e-6)
    }

    @Test func thePlainJoinFadesAtTheCut() {
        let joined = SmoothJoinSplice.plainJoin([Float](repeating: 1, count: 1000), [Float](repeating: 1, count: 1000), rate: Self.rate)
        #expect(joined.count == 2000)
        #expect(joined[999] == 0)
        #expect(joined[1000] == 0)
        #expect(joined[0] == 1)
        #expect(joined[1999] == 1)
    }

    // MARK: - Finding the helper and the weights

    @Test func theEnvironmentWinsThenTheChosenFolderThenCueCansOwn() throws {
        let app = try temporary().appending(path: "CueCan.app/Contents", directoryHint: .isDirectory)
        let helpers = app.appending(path: "Helpers", directoryHint: .isDirectory)
        let models = app.appending(path: "Resources/Models/smooth-cut-f5", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: helpers, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: models, withIntermediateDirectories: true)
        try Data().write(to: helpers.appending(path: "cuecan-ml"))
        let cuecan = helpers.appending(path: "cuecan")

        let standard = SmoothCutHelper.locate(environment: [:], chosenFolder: nil, executableURL: cuecan, applicationSupport: nil)
        #expect(standard.origin == .standard)
        #expect(standard.model.standardizedFileURL == models.standardizedFileURL)
        #expect(standard.executable == helpers.appending(path: "cuecan-ml"))

        let chosen = SmoothCutHelper.locate(environment: [:], chosenFolder: "/Weights/Mine", executableURL: cuecan, applicationSupport: nil)
        #expect(chosen.origin == .custom)
        #expect(chosen.model.path(percentEncoded: false).hasPrefix("/Weights/Mine"))
        #expect(chosen.standardModel.standardizedFileURL == models.standardizedFileURL)

        let environment = SmoothCutHelper.locate(environment: [SmoothCutModelSetting.environmentKey: "/Weights/Test", SmoothCutModelSetting.helperEnvironmentKey: "/bin/ml"],
                                                 chosenFolder: "/Weights/Mine", executableURL: cuecan, applicationSupport: nil)
        #expect(environment.origin == .environment)
        #expect(environment.model.path(percentEncoded: false).hasPrefix("/Weights/Test"))
        #expect(environment.executable == URL(filePath: "/bin/ml"))
    }

    @Test func outsideTheAppCueCansOwnIsInApplicationSupport() throws {
        let support = try temporary()
        let helper = SmoothCutHelper.locate(environment: [:], chosenFolder: nil, executableURL: URL(filePath: "/tmp/nowhere/cuecan"), applicationSupport: support)
        #expect(helper.model.standardizedFileURL == support.appending(path: "CueCan/Models/smooth-cut-f5", directoryHint: .isDirectory).standardizedFileURL)
    }

    @Test func missingWeightsAndAMissingHelperAreSaidPlainly() async throws {
        let none = SmoothCutHelper(executable: nil, model: URL(filePath: "/no/such/folder"), origin: .standard, standardModel: URL(filePath: "/no/such/folder"))
        #expect(await none.inspect() == .missing)
        let gone = SmoothCutHelper(executable: nil, model: URL(filePath: "/no/such/folder"), origin: .custom, standardModel: URL(filePath: "/no/such/folder"))
        #expect(await gone.inspect() == .unreadable("The chosen folder isn't there any more."))
        let weights = try temporary()
        let noHelper = SmoothCutHelper(executable: nil, model: weights, origin: .standard, standardModel: weights)
        #expect(await noHelper.inspect() == .unreadable("Smooth cut's helper isn't in this copy of CueCan."))
        let row = await noHelper.localModel()
        #expect(row.runtime == .mlx)
        #expect(row.state == .unreadable("Smooth cut's helper isn't in this copy of CueCan."))
    }

    @Test func theHelpersReasonIsPassedOn() async throws {
        let weights = try temporary()
        let helper = SmoothCutHelper(executable: try stand(in: weights, inspect: #"{"readable":false,"modelPath":"x","reason":"The folder has no model.safetensors."}"#),
                                     model: weights, origin: .custom, standardModel: weights)
        #expect(await helper.inspect() == .unreadable("The folder has no model.safetensors."))
    }

    // MARK: - Making seams

    @Test func itMakesEachMissingSeamOnceAndRecordsTheModel() async throws {
        let (folder, helper) = try await project()
        let report = try await SmoothJoinProcessor(helper: helper).process(folder)
        #expect(report.problem == nil)
        #expect(report.made == [ClipID(number: 2)])
        let model = try #require(folder.smoothCutModel())
        #expect(model.weightsVersion == "stand-in-weights")
        #expect(model.steps == 8)

        // The seam is the bridge's length, at 48 kHz, and plays in the composition's inputs.
        let edit = try folder.loadEdit()
        let project = try folder.loadProject()
        let join = try #require(SmoothJoinPlan.joins(project: project, edit: edit, transcripts: try folder.loadTranscripts(fixedBy: edit), spellings: [:],
                                                     primaryAudio: folder.primaryAudio(project: project, edit: edit), folder: folder.url, model: model).joins.first)
        let seam = try await AudioFileReader.readMono(try #require(folder.existingBridgeURL(for: join.key)), sampleRate: Self.rate)
        #expect(abs(seam.duration - SmoothJoinSeam.standard.bridgeRange.duration) < 1 / Self.rate)
        // The stand-in returns the window unchanged, so up to the cut the seam is the real voice before it,
        // give or take the trip to 24 kHz and back, which takes away everything above 12 kHz.
        let voice = try await AudioFileReader.readMono(folder.url.appending(path: "recordings/voice.wav"), sampleRate: Self.rate,
                                                       timeRange: TimeRange(start: 2.0 - 0.16, end: 2.0 - 0.01)).samples
        let difference = zip(seam.samples.prefix(voice.count), voice).map { Double($0 - $1) * Double($0 - $1) }.reduce(0, +)
        let energy = voice.map { Double($0) * Double($0) }.reduce(0, +)
        #expect(difference / energy < 0.05)

        // Run again, nothing is made.
        let again = try await SmoothJoinProcessor(helper: helper).process(folder)
        #expect(again.made.isEmpty)
        #expect(again.alreadyMade == 1)
    }

    @Test func aLongerSeamIsMadeAtItsLength() async throws {
        let (folder, helper) = try await project()
        try folder.updateEdit(author: .app, reason: "Longer") { try $0.setSmoothJoin(.long, for: ClipID(number: 2)) }
        let report = try await SmoothJoinProcessor(helper: helper).process(folder)
        #expect(report.made == [ClipID(number: 2)])
        let seams = try FileManager.default.contentsOfDirectory(at: folder.bridgesURL, includingPropertiesForKeys: nil).filter { $0.pathExtension == "wav" }
        #expect(seams.count == 1)
        let seam = try await AudioFileReader.readMono(try #require(seams.first), sampleRate: Self.rate)
        #expect(abs(seam.duration - SmoothJoinSeam.long.bridgeRange.duration) < 1 / Self.rate)
    }

    @Test func aChangedCutGetsANewSeamAndTheOldOneGoes() async throws {
        let (folder, helper) = try await project()
        _ = try await SmoothJoinProcessor(helper: helper).process(folder)
        try folder.updateEdit(author: .app, reason: "Nudge") { $0.main[1].startNudge = 0.05 }
        let report = try await SmoothJoinProcessor(helper: helper).process(folder)
        #expect(report.made == [ClipID(number: 2)])
        let seams = try FileManager.default.contentsOfDirectory(atPath: folder.bridgesURL.path(percentEncoded: false)).filter { $0.hasSuffix(".wav") }
        #expect(seams.count == 1)
    }

    @Test func turningItOffRemovesTheSeam() async throws {
        let (folder, helper) = try await project()
        _ = try await SmoothJoinProcessor(helper: helper).process(folder)
        try folder.updateEdit(author: .app, reason: "Plain") { try $0.setSmoothJoin(false, for: ClipID(number: 2)) }
        _ = try await SmoothJoinProcessor(helper: helper).process(folder)
        let seams = try FileManager.default.contentsOfDirectory(atPath: folder.bridgesURL.path(percentEncoded: false)).filter { $0.hasSuffix(".wav") }
        #expect(seams.isEmpty)
    }

    @Test func withoutTheModelNothingIsMadeAndItSaysWhy() async throws {
        let (folder, _) = try await project()
        let missing = SmoothCutHelper(executable: nil, model: URL(filePath: "/no/such/folder"), origin: .standard, standardModel: URL(filePath: "/no/such/folder"))
        let report = try await SmoothJoinProcessor(helper: missing).process(folder)
        #expect(report.made.isEmpty)
        #expect(report.modelProblem != nil)
        #expect(folder.smoothCutModel() == nil)
    }

    @Test func aFailedJobIsReportedAndTheOthersStillPlayPlain() async throws {
        let (folder, _) = try await project()
        let failing = SmoothCutHelper(executable: try stand(in: try temporary(), failing: true), model: try temporary(), origin: .standard, standardModel: try temporary())
        let report = try await SmoothJoinProcessor(helper: failing).process(folder)
        #expect(report.failures[ClipID(number: 2)] == "The stand-in failed on purpose.")
        #expect(report.problem != nil)
    }

    @Test func aNewModelThatMakesNoSeamLeavesTheOldOnesPlaying() async throws {
        let (folder, helper) = try await project()
        _ = try await SmoothJoinProcessor(helper: helper).process(folder)
        let before = try FileManager.default.contentsOfDirectory(atPath: folder.bridgesURL.path(percentEncoded: false)).filter { $0.hasSuffix(".wav") }
        #expect(before.count == 1)
        let weights = try temporary()
        let newer = #"{"readable":true,"modelPath":"x","weightsVersion":"newer-weights","defaults":{"steps":8,"cfgStrength":2,"swayCoef":-1}}"#
        let failing = SmoothCutHelper(executable: try stand(in: weights, inspect: newer, failing: true), model: weights, origin: .custom, standardModel: weights)
        let report = try await SmoothJoinProcessor(helper: failing).process(folder)
        #expect(!report.failures.isEmpty)
        #expect(folder.smoothCutModel()?.weightsVersion == "stand-in-weights")
        let after = try FileManager.default.contentsOfDirectory(atPath: folder.bridgesURL.path(percentEncoded: false)).filter { $0.hasSuffix(".wav") }
        #expect(after == before)
    }

    @Test func settlingKeepsWhatTheEditNeedsNowEvenIfThePassDidntKnow() async throws {
        let (folder, helper) = try await project()
        _ = try await SmoothJoinProcessor(helper: helper).process(folder)
        // As if another pass, planned for an older edit, finished now and kept none of today's seams.
        try folder.settleBridges(recording: nil, keeping: [])
        #expect(folder.hasBridges)
        try folder.updateEdit(author: .app, reason: "Plain") { try $0.setSmoothJoin(false, for: ClipID(number: 2)) }
        try folder.settleBridges(recording: nil, keeping: [])
        #expect(!folder.hasBridges)
    }

    @Test func withoutTheModelSeamsTheEditStillNeedsStay() async throws {
        let (folder, helper) = try await project()
        _ = try await SmoothJoinProcessor(helper: helper).process(folder)
        let missing = SmoothCutHelper(executable: nil, model: URL(filePath: "/no/such/folder"), origin: .standard, standardModel: URL(filePath: "/no/such/folder"))
        _ = try await SmoothJoinProcessor(helper: missing).process(folder)
        #expect(folder.hasBridges)
    }

    @Test func anIneligibleCutIsSkippedWithAReason() async throws {
        let (folder, helper) = try await project()
        // Muted after it was smoothed, as only a change outside the edit's operations could leave it.
        var edit = try folder.loadEdit()
        edit.main[0].isMuted = true
        try ProjectJSON.encoder.encode(edit).write(to: folder.editFileURL)
        let report = try await SmoothJoinProcessor(helper: helper).process(folder)
        #expect(report.skipped[ClipID(number: 2)]?.contains("muted") == true)
        #expect(report.made.isEmpty)
    }

    // MARK: - Fixtures

    private func temporary() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "cuecan-smooth-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// A project with a 6 s voice and two clips, 0–2 s and 3–6 s, the cut into the second smoothed.
    private func project() async throws -> (ProjectFolder, SmoothCutHelper) {
        let folder = try ProjectFolder.create(at: try temporary().appending(path: "Take"), title: "Smooth")
        try AudioFileWriter.writeWAV(AudioSamples(samples: Self.voice(seconds: 6), sampleRate: Self.rate), to: folder.url.appending(path: "recordings/voice.wav"))
        let project = try folder.updateProject {
            $0.addSource(name: "Voice", origin: .recorded, tracks: [
                SourceTrack(kind: .microphone, file: .inProject("recordings/voice.wav"),
                            media: MediaInfo(duration: 6, audio: .init(sampleRate: 48_000, channels: 1, codec: "lpcm"))),
            ])
        }
        let source = try #require(project.sources.first).id
        try folder.updateEdit(author: .system("Test"), reason: "Two clips") { edit in
            edit.main = [Clip(id: ClipID(number: 1), source: source, sourceIn: 0, sourceOut: 2),
                         Clip(id: ClipID(number: 2), source: source, sourceIn: 3, sourceOut: 6)]
            edit.nextClipNumber = 3
            try edit.setSmoothJoin(true, for: ClipID(number: 2))
        }
        let weights = try temporary()
        return (folder, SmoothCutHelper(executable: try stand(in: weights), model: weights, origin: .standard, standardModel: weights))
    }

    /// A stand-in for `cuecan-ml` that speaks its JSON: it says the weights are readable and hands each
    /// window back unchanged as the model's output, or fails every job.
    private func stand(in folder: URL, inspect: String? = nil, failing: Bool = false) throws -> URL {
        let readable = #"{"readable":true,"modelPath":"stand-in","weightsVersion":"stand-in-weights","defaults":{"steps":8,"cfgStrength":2,"swayCoef":-1}}"#
        let script = """
            #!/bin/sh
            if [ "$1" = "inspect-model" ]; then echo '\(inspect ?? readable)'; exit 0; fi
            shift
            while [ $# -gt 0 ]; do
              case "$1" in --jobs) JOBS="$2"; shift 2;; --report) REPORT="$2"; shift 2;; *) shift;; esac
            done
            echo '{"event":"loaded","weightsVersion":"stand-in-weights","loadSeconds":0}'
            ENTRIES=""
            i=0
            while ID=$(plutil -extract jobs.$i.id raw -o - "$JOBS" 2>/dev/null); do
              if [ "\(failing ? "yes" : "no")" = "yes" ]; then
                ENTRY="{\\"id\\":\\"$ID\\",\\"ok\\":false,\\"error\\":\\"The stand-in failed on purpose.\\"}"
              else
                cp "$(plutil -extract jobs.$i.wav raw -o - "$JOBS")" "$(plutil -extract jobs.$i.out raw -o - "$JOBS")"
                ENTRY="{\\"id\\":\\"$ID\\",\\"ok\\":true,\\"seconds\\":0}"
              fi
              ENTRIES="${ENTRIES:+$ENTRIES,}$ENTRY"
              i=$((i + 1))
              echo "{\\"event\\":\\"job\\",\\"id\\":\\"$ID\\",\\"index\\":$i,\\"total\\":$i,\\"ok\\":true,\\"seconds\\":0}"
            done
            echo "{\\"weightsVersion\\":\\"stand-in-weights\\",\\"steps\\":8,\\"cfgStrength\\":2,\\"swayCoef\\":-1,\\"jobs\\":[$ENTRIES]}" > "$REPORT"
            echo "{\\"event\\":\\"done\\",\\"report\\":\\"$REPORT\\"}"
            """
        let url = folder.appending(path: "cuecan-ml")
        try script.write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path(percentEncoded: false))
        return url
    }
}

/// A small seeded generator, so the synthetic voice is the same on every run.
struct SeededGenerator: RandomNumberGenerator {
    var state: UInt64
    init(seed: UInt64) { state = seed &+ 0x9E37_79B9_7F4A_7C15 }
    mutating func next() -> UInt64 {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        var value = state
        value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
        return value ^ (value >> 31)
    }
}
