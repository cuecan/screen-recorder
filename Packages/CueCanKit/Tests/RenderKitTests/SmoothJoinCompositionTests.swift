import AVFoundation
import Foundation
import ProjectKit
import Testing
@testable import RenderKit

/// A smoothed cut's seam in the composition (docs/decisions.md, 102): it plays over the cut on a lane of its
/// own once made, the timeline keeps its length, and every other case plays the plain cut. Synthetic tones
/// check the plumbing only; how a seam sounds is for the ear.
@Suite struct SmoothJoinCompositionTests {
    let model = SmoothCutModel(weightsVersion: "test-weights", steps: 32, cfgStrength: 2, swayCoef: -1)
    /// The voice is a quiet 220 Hz tone; the seam a louder one, so either can be told apart by level.
    let voiceAmplitude: Float = 0.06
    let bridgeAmplitude: Float = 0.24
    /// Where the cut is on the timeline: the first clip's length.
    let cut = 1.0

    /// Two clips of one take, 0–1.0 s and 1.5–2.5 s, with the cut into the second smoothed.
    private func fixture(writingBridge: Bool = true) async throws -> (ProjectFolder, URL?) {
        let folder = try ProjectFolder.create(at: FileManager.default.temporaryDirectory.appending(path: "cuecan-smooth-join-\(UUID())"),
                                              title: "Smooth join plumbing")
        let recordings = folder.url(for: .recordings)
        try await SyntheticMedia.writeVideo(SyntheticMedia.blue, width: 64, height: 64, seconds: 3, to: recordings.appending(path: "camera.mov"))
        try SyntheticMedia.writeTone(seconds: 3, amplitude: voiceAmplitude, to: recordings.appending(path: "voice.wav"))
        let project = try folder.updateProject {
            $0.addSource(name: "Synthetic", origin: .recorded, tracks: [
                SourceTrack(kind: .camera, file: .inProject("recordings/camera.mov"),
                            media: MediaInfo(duration: 3, video: .init(width: 64, height: 64, frameRate: 30, captureRate: 30, codec: "avc1"))),
                SourceTrack(kind: .microphone, file: .inProject("recordings/voice.wav"),
                            media: MediaInfo(duration: 3, audio: .init(sampleRate: 48_000, channels: 1, codec: "lpcm"))),
            ])
        }
        let source = try #require(project.sources.first)
        try folder.updateEdit(author: .system("Test"), reason: "Two clips") { edit in
            edit.main = [Clip(id: ClipID(number: 1), source: source.id, sourceIn: 0, sourceOut: 1.0, layout: .camera),
                         Clip(id: ClipID(number: 2), source: source.id, sourceIn: 1.5, sourceOut: 2.5, layout: .camera)]
            edit.nextClipNumber = 3
            try edit.setSmoothJoin(true, for: ClipID(number: 2))
        }
        guard writingBridge else { return (folder, nil) }
        let inputs = try RenderInputs.load(folder)
        let join = try #require(SmoothJoinPlan.joins(project: inputs.project, edit: inputs.edit, transcripts: inputs.transcripts,
                                                     spellings: inputs.spellings, primaryAudio: inputs.primaryAudio, folder: folder.url,
                                                     model: model).joins.first)
        let temporary = FileManager.default.temporaryDirectory.appending(path: "bridge-\(UUID()).wav")
        try SyntheticMedia.writeTone(seconds: SmoothJoinPlan.bridgeRange.duration, frequency: 1000, amplitude: bridgeAmplitude, to: temporary)
        try folder.installBridge(temporary, for: join.key)
        try folder.saveSmoothCutModel(model)
        return (folder, folder.bridgeURL(for: join.key))
    }

    private func level(_ samples: [Float], from start: Double, to end: Double) -> Double {
        let part = samples[Int(start * 48_000)..<min(samples.count, Int(end * 48_000))]
        return sqrt(part.reduce(0) { $0 + Double($1) * Double($1) } / Double(max(1, part.count)))
    }

    /// The seam's level, a sine at `bridgeAmplitude`.
    private var bridgeLevel: Double { Double(bridgeAmplitude) / 2.squareRoot() }
    private var voiceLevel: Double { Double(voiceAmplitude) / 2.squareRoot() }

    @Test func theSeamPlaysOverTheCutAndTheTimelineKeepsItsLength() async throws {
        let (folder, bridge) = try await fixture()
        defer { try? FileManager.default.removeItem(at: folder.url) }
        let inputs = try RenderInputs.load(folder)
        #expect(inputs.smoothJoinBridges[ClipID(number: 2)]?.file == bridge)
        let built = try await CompositionBuilder.build(inputs, output: .landscape, scale: 0.1)
        let plain = try await CompositionBuilder.build(inputs.withEdit { $0.main[1].smoothJoin = false }, output: .landscape, scale: 0.1)
        #expect(built.composition.duration == plain.composition.duration)
        #expect(built.audioTrackIDs.count == plain.audioTrackIDs.count + 1, "The seam has a lane of its own")

        let mix = try await AudioMixRenderer.render(built)
        #expect(mix.count == Int(2.0 * 48_000), "The sound is as long as the picture")
        // Inside the seam's crossfades, only the seam plays.
        #expect(abs(level(mix, from: cut - 0.13, to: cut + 0.13) - bridgeLevel) < 0.01)
        // Clear of the seam, the voice plays as before.
        #expect(abs(level(mix, from: cut - 0.5, to: cut - 0.2) - voiceLevel) < 0.005)
        #expect(abs(level(mix, from: cut + 0.2, to: cut + 0.5) - voiceLevel) < 0.005)
        // Each crossfade is the seam's level rising as the voice's falls: never louder than the seam, never silent.
        let crossfade = level(mix, from: cut - 0.16, to: cut - 0.14)
        #expect(crossfade > voiceLevel * 0.5 && crossfade < bridgeLevel)
    }

    @Test func aSeamNotMadeYetPlaysThePlainCut() async throws {
        let (folder, _) = try await fixture(writingBridge: false)
        defer { try? FileManager.default.removeItem(at: folder.url) }
        let inputs = try RenderInputs.load(folder)
        #expect(inputs.smoothJoinBridges.isEmpty)
        let built = try await CompositionBuilder.build(inputs, output: .landscape, scale: 0.1)
        let plain = try await CompositionBuilder.build(inputs.withEdit { $0.main[1].smoothJoin = false }, output: .landscape, scale: 0.1)
        #expect(built.audioTrackIDs.count == plain.audioTrackIDs.count)
        let mix = try await AudioMixRenderer.render(built)
        #expect(mix.count == Int(2.0 * 48_000))
        #expect(abs(level(mix, from: cut - 0.13, to: cut - 0.01) - voiceLevel) < 0.005)
        #expect(abs(level(mix, from: cut + 0.01, to: cut + 0.13) - voiceLevel) < 0.005)
    }

    @Test func aSeamForAnotherModelIsntPlayed() async throws {
        let (folder, _) = try await fixture()
        defer { try? FileManager.default.removeItem(at: folder.url) }
        var other = model
        other.weightsVersion = "newer-weights"
        try folder.saveSmoothCutModel(other)
        #expect(try RenderInputs.load(folder).smoothJoinBridges.isEmpty)
    }

    @Test func aChangedCutPlaysPlainUntilItsSeamIsMade() async throws {
        let (folder, _) = try await fixture()
        defer { try? FileManager.default.removeItem(at: folder.url) }
        let inputs = try RenderInputs.load(folder)
        // Nudged in memory, as a trim preview does: the seam was made for the cut before the nudge.
        let nudged = inputs.withEdit { $0.main[1].startNudge = 0.05 }
        let built = try await CompositionBuilder.build(nudged, output: .landscape, scale: 0.1)
        let plain = try await CompositionBuilder.build(nudged.withEdit { $0.main[1].smoothJoin = false }, output: .landscape, scale: 0.1)
        #expect(built.audioTrackIDs.count == plain.audioTrackIDs.count)
        // Saved, the nudge gives the cut a new key, which has no seam yet.
        try folder.updateEdit(author: .app, reason: "Nudge") { $0.main[1].startNudge = 0.05 }
        let reloaded = try RenderInputs.load(folder)
        #expect(reloaded.edit.main[1].smoothJoin)
        #expect(reloaded.smoothJoinBridges.isEmpty)
    }

    @Test func aClipTooShortForTheSeamPlaysThePlainCut() async throws {
        let (folder, _) = try await fixture()
        defer { try? FileManager.default.removeItem(at: folder.url) }
        let inputs = try RenderInputs.load(folder)
        let bridge = try #require(inputs.smoothJoinBridges[ClipID(number: 2)])
        // The first clip shortened to 0.3 s from its start, which keeps the cut where the seam was made for it.
        let short = inputs.withEdit { $0.main[0].startNudge = 0.7 }
        #expect(bridge.fits(outgoing: short.edit.main[0], incoming: short.edit.main[1]))
        let built = try await CompositionBuilder.build(short, output: .landscape, scale: 0.1)
        let plain = try await CompositionBuilder.build(short.withEdit { $0.main[1].smoothJoin = false }, output: .landscape, scale: 0.1)
        #expect(built.audioTrackIDs.count == plain.audioTrackIDs.count)
        #expect(built.composition.duration == plain.composition.duration)
    }

    @Test func eachClipsLevelCarriesAcrossTheSeam() async throws {
        let (folder, _) = try await fixture()
        defer { try? FileManager.default.removeItem(at: folder.url) }
        try folder.updateEdit(author: .app, reason: "Quieter") { $0.main[1].voiceLevel = -12 }
        let inputs = try RenderInputs.load(folder)
        #expect(inputs.smoothJoinBridges[ClipID(number: 2)] != nil, "A level change needs no new seam")
        let mix = try await AudioMixRenderer.render(CompositionBuilder.build(inputs, output: .landscape, scale: 0.1))
        // The seam glides from the first clip's level to the second's.
        #expect(level(mix, from: cut - 0.13, to: cut - 0.09) > level(mix, from: cut + 0.09, to: cut + 0.13) * 2)
        #expect(level(mix, from: cut + 0.2, to: cut + 0.5) < voiceLevel * 0.3)
    }

    @Test func anExportKeepsItsOwnLinkToTheSeam() async throws {
        let (folder, bridge) = try await fixture()
        defer { try? FileManager.default.removeItem(at: folder.url) }
        let inputs = try RenderInputs.load(folder)
        let snapshot = try ExportAudioSnapshot.capture(inputs)
        let retained = try #require(snapshot.inputs.smoothJoinBridges[ClipID(number: 2)]?.file)
        #expect(retained != bridge)
        let original = try #require(bridge)
        let originalNumber = try FileManager.default.attributesOfItem(atPath: original.path)[.systemFileNumber] as? NSNumber
        let retainedNumber = try FileManager.default.attributesOfItem(atPath: retained.path)[.systemFileNumber] as? NSNumber
        #expect(originalNumber == retainedNumber)
        // A later pass removing the seam doesn't take it from the export.
        folder.pruneBridges(keeping: [])
        #expect(FileManager.default.fileExists(atPath: retained.path))
        let plan = ExportPlan(inputs: snapshot.inputs, destination: folder.url.appending(path: "out"),
                              kind: .finished(outputs: [], transcript: true, settings: .init()))
        let decoded = try JSONDecoder().decode(ExportPlan.self, from: JSONEncoder().encode(plan))
        #expect(decoded.inputs.smoothJoinBridges == snapshot.inputs.smoothJoinBridges)
        try snapshot.release()
        #expect(!FileManager.default.fileExists(atPath: retained.path))
    }

    @Test func togglingOrMakingASeamNeedsANewComposition() async throws {
        let (folder, _) = try await fixture()
        defer { try? FileManager.default.removeItem(at: folder.url) }
        let inputs = try RenderInputs.load(folder)
        #expect(!inputs.differsOnlyInMix(from: inputs.withEdit { $0.main[1].smoothJoin = false }))
        #expect(!inputs.differsOnlyInFraming(from: inputs.withEdit { $0.main[1].smoothJoin = false }))
        let without = inputs.withFiles(primaryAudio: inputs.primaryAudio, smoothJoinBridges: [:])
        #expect(!inputs.differsOnlyInMix(from: without))
        #expect(inputs.differsOnlyInMix(from: inputs.withEdit { $0.main[1].voiceLevel = -3 }))
    }
}
