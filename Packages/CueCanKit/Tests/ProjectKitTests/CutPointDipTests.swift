// Copyright (c) 2026 Jelled Media, LLC.
// Source-available (CueCan Source-Available License, see LICENSE): not open source; no reuse in other products.

import Foundation
import Testing
@testable import ProjectKit

/// Cuts between running words land in the gap before the next word when the source's levels are measured
/// (``CutPointSnapper``, docs/decisions.md, 101).
struct CutPointDipTests {
    let source = SourceID(number: 1)

    /// 10 ms frames over 3 s of speech at −20 dB, with whatever frames are set.
    func envelope(_ set: [Int: Double] = [:]) -> SoundEnvelope {
        var levels = [Double](repeating: -20, count: 300)
        for (frame, level) in set { levels[frame] = level }
        return SoundEnvelope(levels: levels, frameDuration: 0.01)
    }

    /// "have uh these" as the timing model left it: "uh" placed late and given 40 ms, with real gaps at 0.785 s
    /// (before the filler) and 1.345 s (before "these").
    var filler: Transcript {
        TranscriptBuilder.make(source: source, duration: 3.0,
                               [.word("have", 0.5, 0.92), .word("uh", 0.92, 0.96), .word("these", 1.32, 1.6)])
    }

    let gaps: [Int: Double] = [77: -34, 78: -40, 79: -34, 133: -38, 134: -45, 135: -38]

    @Test func aCutBetweenRunningWordsLandsInTheGapBeforeTheNextWord() {
        let snapper = CutPointSnapper(transcript: filler, envelope: envelope(gaps))
        #expect(snapper.boundary(before: 1).isClose(to: 0.785), "Before the filler, not at its late start.")
        #expect(snapper.boundary(before: 2).isClose(to: 1.345), "After the whole filler, in the gap before \"these\".")
    }

    @Test func cuttingTheFillerTakesOutEverythingBetweenTheGaps() throws {
        let snapper = CutPointSnapper(transcript: filler, envelope: envelope(gaps))
        let time = try snapper.timeRange(for: ItemRange(w(2)))
        #expect(time.start.isClose(to: 0.785))
        #expect(time.end.isClose(to: 1.345))
    }

    @Test func withoutLevelsOrADipTheCutIsHalfwayAsBefore() {
        #expect(CutPointSnapper(transcript: filler).boundary(before: 2).isClose(to: 1.14))
        #expect(CutPointSnapper(transcript: filler, envelope: envelope()).boundary(before: 2).isClose(to: 1.14))
    }

    @Test func aDipInsideTheEarlierWordIsOutOfReach() {
        // A short first word with a dip just after it starts: the search stops 30 ms after that start.
        let transcript = TranscriptBuilder.make(source: source, duration: 3.0,
                                                [.word("in", 1.0, 1.1), .word("the", 1.12, 1.5)])
        let snapper = CutPointSnapper(transcript: transcript, envelope: envelope([100: -30, 101: -40, 102: -30]))
        #expect(snapper.boundary(before: 1).isClose(to: 1.11))
    }

    @Test func aDipTooFarBackIsOutOfReach() {
        // 0.35 s before the next word starts: past the 0.3 s look-back.
        let transcript = TranscriptBuilder.make(source: source, duration: 3.0,
                                                [.word("long", 0.2, 1.1), .word("next", 1.15, 1.5)])
        let snapper = CutPointSnapper(transcript: transcript, envelope: envelope([79: -30, 80: -40, 81: -30]))
        #expect(snapper.boundary(before: 1).isClose(to: 1.125))
    }

    @Test func edgesAtSilencesDoNotUseTheLevels() {
        let levels = envelope([95: -30, 96: -40, 97: -30, 250: -30, 251: -40, 252: -30])
        let measured = CutPointSnapper(transcript: talkingHead, settings: testPads, envelope: levels)
        let plain = CutPointSnapper(transcript: talkingHead, settings: testPads)
        for index in 0...talkingHead.items.count {
            let before = index > 0 ? talkingHead.items[index - 1] : nil
            let after = index < talkingHead.items.count ? talkingHead.items[index] : nil
            if case .word? = before, case .word? = after { continue }
            #expect(measured.boundary(before: index) == plain.boundary(before: index), "Boundary \(index)")
        }
    }

    @Test func boundariesStayInOrderAroundVeryShortWords() {
        // Words of 10 to 40 ms with a dip in every other frame: each boundary still comes after the last.
        let transcript = TranscriptBuilder.make(source: source, duration: 3.0, [
            .word("a", 1.0, 1.04), .word("b", 1.05, 1.06), .word("c", 1.07, 1.08), .word("d", 1.09, 1.3), .word("e", 1.31, 1.6),
        ])
        var set: [Int: Double] = [:]
        for frame in stride(from: 1, to: 300, by: 2) { set[frame] = -32 }
        let snapper = CutPointSnapper(transcript: transcript, envelope: envelope(set))
        for index in transcript.items.indices {
            #expect(snapper.boundary(before: index + 1) >= snapper.boundary(before: index), "Item \(index)")
        }
    }

    @Test func theIndexHandsEachTranscriptItsOwnSourcesLevels() throws {
        let other = SourceID(number: 2)
        let index = TranscriptIndex([filler], envelopes: [source: envelope(gaps), other: envelope()])
        #expect(index.cutPoints(in: filler).boundary(before: 2).isClose(to: 1.345))
        #expect(TranscriptIndex([filler]).cutPoints(in: filler).boundary(before: 2).isClose(to: 1.14))
    }

    @Test func loadingTranscriptsAttachesLevelsMeasuredFromTheMic() throws {
        let folder = try ProjectFolder.create(at: try makeTemporaryFolder(), title: "Dips")
        let mic = FileReference.external(URL(filePath: "/tmp/mic.wav"))
        var id: SourceID?
        try folder.updateProject { project in
            id = project.addSource(name: "Take", origin: .recorded,
                                   tracks: [SourceTrack(kind: .microphone, file: mic, media: MediaInfo(duration: 3))]).id
        }
        let source = try #require(id)
        let draft = TranscriptDraft(engine: "test", silenceDetector: "energy", language: "en", audioDuration: 3, items: [
            .word(.init(text: "have", start: 0.5, end: 0.92)), .word(.init(text: "uh", start: 0.92, end: 0.96)),
            .word(.init(text: "these", start: 1.32, end: 1.6)),
        ])
        let transcript = try folder.addTranscript(draft, for: source)
        let boundary = { try folder.loadTranscripts().cutPoints(in: transcript).boundary(before: 2) }
        #expect(try boundary().isClose(to: 1.14), "No levels yet: halfway.")

        try folder.saveLevels(SourceLevels(source: source, original: .external(URL(filePath: "/tmp/other.wav")), detector: "energy",
                                           threshold: -50, minimumSound: 0.03, envelope: envelope(gaps)))
        #expect(try boundary().isClose(to: 1.14), "Levels from another file don't apply.")

        try folder.saveLevels(SourceLevels(source: source, original: mic, detector: "energy",
                                           threshold: -50, minimumSound: 0.03, envelope: envelope(gaps)))
        #expect(try boundary().isClose(to: 1.345))
    }
}
