// Copyright (c) 2026 Jelled Media, LLC.
// Source-available (CueCan Source-Available License, see LICENSE): not open source; no reuse in other products.

import Foundation
import Testing
@testable import ProjectKit

/// Smoothed cuts (docs/decisions.md, 102): the edit's flag, what can be smoothed, what keeps or loses it, and
/// the key a seam is stored under.
@Suite struct SmoothJoinTests {
    let source = SourceID(number: 1)
    let other = SourceID(number: 2)

    /// Three clips of one source with cuts between them: 1.0–3.0, 4.0–6.0 and 6.5–9.0.
    func threeClips() -> Edit {
        var edit = Edit()
        for (start, end) in [(1.0, 3.0), (4.0, 6.0), (6.5, 9.0)] {
            edit.main.append(Clip(id: edit.makeClipID(), source: source, sourceIn: start, sourceOut: end))
        }
        return edit
    }

    func project(sources: [SourceID] = [SourceID(number: 1)]) -> Project {
        var project = Project(title: "Smooth")
        project.sources = sources.map { id in
            Source(id: id, name: "Take", origin: .recorded, tracks: [
                SourceTrack(kind: .microphone, file: FileReference(path: "recordings/\(id)-mic.wav"), startOffset: 0.25,
                            media: MediaInfo(duration: 20, audio: MediaInfo.Audio(sampleRate: 48_000, channels: 1, codec: "lpcm"))),
            ])
        }
        return project
    }

    let model = SmoothCutModel(weightsVersion: "abc", steps: 32, cfgStrength: 2, swayCoef: -1)

    // MARK: - The flag

    @Test func roundTripsAndIsOnlyWrittenWhenSet() throws {
        var edit = threeClips()
        try edit.setSmoothJoin(true, for: edit.main[1].id)
        let data = try ProjectJSON.encoder.encode(edit)
        let read = try ProjectJSON.decoder.decode(Edit.self, from: data)
        #expect(read == edit)
        #expect(read.main.map(\.smoothJoin) == [false, true, false])
        let text = String(decoding: data, as: UTF8.self)
        #expect(text.components(separatedBy: "smoothJoin").count == 2)
    }

    @Test func refusesTheFirstClipAndASplit() throws {
        var edit = threeClips()
        let first = edit.main[0].id
        #expect(throws: EditError.cannotSmoothJoin(first, .firstClip)) { try edit.setSmoothJoin(true, for: first) }
        let (_, second) = try edit.split(at: 0.5)
        #expect(throws: EditError.cannotSmoothJoin(second.id, .startsAtSplit)) { try edit.setSmoothJoin(true, for: second.id) }
    }

    @Test func refusesMutedSpedUpAndShortClips() throws {
        var edit = threeClips()
        let second = edit.main[1].id
        try edit.setMuted(true, for: edit.main[0].id)
        #expect(throws: EditError.cannotSmoothJoin(second, .muted)) { try edit.setSmoothJoin(true, for: second) }
        try edit.setMuted(false, for: edit.main[0].id)
        try edit.setSpeed(try #require(ClipSpeed(rate: 1.5)), for: second)
        #expect(throws: EditError.cannotSmoothJoin(second, .spedUp)) { try edit.setSmoothJoin(true, for: second) }
        try edit.setSpeed(.normal, for: second)
        edit.main[0].sourceOut = edit.main[0].sourceIn + 0.3
        #expect(throws: EditError.cannotSmoothJoin(second, .tooShort(.tight))) { try edit.setSmoothJoin(true, for: second) }
    }

    @Test func turningOffIsAlwaysAllowed() throws {
        var edit = threeClips()
        try edit.setSmoothJoin(false, for: edit.main[0].id)
        #expect(edit.main[0].smoothJoin == false)
    }

    @Test func anUnknownClipIsRefused() {
        var edit = threeClips()
        let missing = ClipID(number: 99)
        #expect(throws: EditError.unknownClip(missing)) { try edit.setSmoothJoin(true, for: missing) }
    }

    // MARK: - Settling after a change

    func settled(_ change: (inout Edit) throws -> Void) throws -> Edit {
        var before = threeClips()
        try before.setSmoothJoin(true, for: before.main[1].id)
        var after = before
        try change(&after)
        after.settleSmoothJoins(after: before)
        return after
    }

    @Test func aNudgeKeepsIt() throws {
        let edit = try settled { edit in edit.main[1].startNudge = 0.05; edit.main[0].endNudge = -0.05 }
        #expect(edit.main[1].smoothJoin)
    }

    @Test func aLevelChangeKeepsIt() throws {
        let edit = try settled { edit in edit.main[1].voiceLevel = -3 }
        #expect(edit.main[1].smoothJoin)
    }

    @Test func deletingTheClipBeforeClearsIt() throws {
        let edit = try settled { edit in try edit.removeClip(edit.main[0].id) }
        #expect(edit.main.allSatisfy { !$0.smoothJoin })
    }

    @Test func deletingTheClipBeforeInTheMiddleMakesADifferentCut() throws {
        var before = threeClips()
        try before.setSmoothJoin(true, for: before.main[2].id)
        var after = before
        try after.removeClip(after.main[1].id)
        after.settleSmoothJoins(after: before)
        #expect(after.main.allSatisfy { !$0.smoothJoin })
    }

    @Test func mutingOrSpeedingUpClearsIt() throws {
        #expect(try !settled { edit in try edit.setMuted(true, for: edit.main[0].id) }.main[1].smoothJoin)
        #expect(try !settled { edit in try edit.setSpeed(try #require(ClipSpeed(rate: 2)), for: edit.main[1].id) }.main[1].smoothJoin)
    }

    @Test func cuttingFurtherIntoTheCutClearsIt() throws {
        let edit = try settled { edit in edit.remove(TimeRange(start: 4.0, end: 4.5), from: source) }
        #expect(edit.main[1].sourceIn == 4.5)
        #expect(!edit.main[1].smoothJoin)
    }

    @Test func cuttingElsewhereInTheClipKeepsIt() throws {
        let edit = try settled { edit in edit.remove(TimeRange(start: 5.0, end: 5.2), from: source) }
        // The clip after the cut is cut in two; the cut into its first piece is the same cut.
        #expect(edit.main.count == 4)
        #expect(edit.main[1].smoothJoin)
        #expect(!edit.main[2].smoothJoin)
    }

    @Test func cuttingTheClipBeforeInTheMiddleKeepsIt() throws {
        let edit = try settled { edit in edit.remove(TimeRange(start: 2.0, end: 2.2), from: source) }
        // The clip before is cut in two: its second piece ends where the old clip did.
        #expect(edit.main.count == 4)
        #expect(edit.main[2].smoothJoin)
    }

    @Test func puttingTheWordsBackJoinsTheClipsAndTheSmoothingGoes() throws {
        let edit = try settled { edit in edit.restore(TimeRange(start: 3.0, end: 4.0), from: source) }
        #expect(edit.main.count == 2)
        #expect(edit.main.allSatisfy { !$0.smoothJoin })
    }

    @Test func savingSettlesIt() throws {
        let folder = try ProjectFolder.create(at: try makeTemporaryFolder().appending(path: "Smooth"), title: "Smooth")
        try folder.updateEdit(author: .app, reason: "Clips") { edit in edit = threeClips() }
        try folder.updateEdit(author: .app, reason: "Smooth cut") { edit in try edit.setSmoothJoin(true, for: edit.main[1].id) }
        #expect(try folder.loadEdit().main[1].smoothJoin)
        try folder.updateEdit(author: .app, reason: "Delete") { edit in try edit.removeClip(edit.main[0].id) }
        #expect(try folder.loadEdit().main.allSatisfy { !$0.smoothJoin })
        try folder.undo()
        #expect(try folder.loadEdit().main[1].smoothJoin)
    }

    // MARK: - The plan and the key

    func joins(_ edit: Edit, project: Project? = nil, primaryAudio: [SourceID: URL] = [:], transcripts: [Transcript] = [],
               spellings: [SourceID: VocabularySpellings] = [:], model: SmoothCutModel? = nil) -> (joins: [SmoothJoinPlan.Join], skipped: [ClipID: SmoothJoinPlan.Skip]) {
        SmoothJoinPlan.joins(project: project ?? self.project(), edit: edit, transcripts: TranscriptIndex(transcripts, fixes: edit.fixes),
                             spellings: spellings, primaryAudio: primaryAudio, folder: URL(filePath: "/tmp/Smooth/"), model: model ?? self.model)
    }

    func smoothed() throws -> Edit {
        var edit = threeClips()
        try edit.setSmoothJoin(true, for: edit.main[1].id)
        return edit
    }

    @Test func aJoinsWindowIsTheVoiceEitherSideInFileTime() throws {
        let edit = try smoothed()
        let join = try #require(joins(edit).joins.first)
        #expect(join.clip == edit.main[1].id)
        #expect(join.outgoing == edit.main[0].id)
        #expect(join.time.isClose(to: 2.0))
        // The mic starts 0.25 s into the source, so its file is 0.25 s behind. The first clip is only 2 s long.
        #expect(join.outgoingWindow.start.isClose(to: 0.75))
        #expect(join.outgoingWindow.end.isClose(to: 2.75))
        #expect(join.incomingWindow.start.isClose(to: 3.75))
        #expect(join.incomingWindow.end.isClose(to: 5.75))
        #expect(join.cutInWindow.isClose(to: 2.0))
        #expect(join.span.start.isClose(to: 1.85))
        #expect(join.span.end.isClose(to: 2.15))
        #expect(join.outgoingFile.path(percentEncoded: false) == "/tmp/Smooth/recordings/src_1-mic.wav")
    }

    @Test func theWindowIsThreeSecondsAtMost() throws {
        var edit = Edit()
        edit.main = [Clip(id: edit.makeClipID(), source: source, sourceIn: 0.5, sourceOut: 8),
                     Clip(id: edit.makeClipID(), source: source, sourceIn: 10, sourceOut: 19)]
        try edit.setSmoothJoin(true, for: edit.main[1].id)
        let join = try #require(joins(edit).joins.first)
        #expect(join.outgoingWindow.duration.isClose(to: 3))
        #expect(join.incomingWindow.duration.isClose(to: 3))
    }

    @Test func theCleanedVoicePlaysWhenThereIsOne() throws {
        let cleaned = URL(filePath: "/tmp/Smooth/audio/src_1-natural50-clear50-X.wav")
        let join = try #require(joins(try smoothed(), primaryAudio: [source: cleaned]).joins.first)
        #expect(join.outgoingFile == cleaned)
        #expect(join.incomingFile == cleaned)
    }

    @Test func theTextIsTheWordsSaidInTheWindowWithFixesAndSpellings() throws {
        var edit = Edit()
        edit.main = [Clip(id: edit.makeClipID(), source: source, sourceIn: 0, sourceOut: 2.6),
                     Clip(id: edit.makeClipID(), source: source, sourceIn: 3.0, sourceOut: 7.0)]
        try edit.setSmoothJoin(true, for: edit.main[1].id)
        var plan = joins(edit, transcripts: [talkingHead])
        // Across the cut, a trailing period is dropped and the context window snaps out to whole words.
        #expect(plan.joins.first?.text == "Hello there this is the take. This is")
        // A spelling replaces words; it changes the text, and so the key.
        let before = try #require(plan.joins.first?.key)
        let spelling = VocabularySpellings(source: source, terms: ["Hullo"], spellings: [.init(words: range(w(1), w(1)), text: "Hullo")])
        plan = joins(edit, transcripts: [talkingHead], spellings: [source: spelling])
        #expect(plan.joins.first?.text == "Hullo there this is the take. This is")
        #expect(plan.joins.first?.key != before)
    }

    @Test func tightSpanFollowsTheWordsEitherSideOfTheCut() throws {
        // Outgoing clip ends at 11.867 after "smooth" (10.96–11.44) and "cut" (11.44–11.97).
        // Incoming clip starts at 18.917 before "Feature" (19.04–19.52) and "is" (19.52–19.68).
        let transcript = Transcript(
            source: source, engine: "test", silenceDetector: "none", language: "en", audioDuration: 22,
            items: [
                .word(Word(id: WordID(number: 1), text: "our", start: 10.80, end: 10.96)),
                .word(Word(id: WordID(number: 2), text: "smooth", start: 10.96, end: 11.44)),
                .word(Word(id: WordID(number: 3), text: "cut", start: 11.44, end: 11.97)),
                .word(Word(id: WordID(number: 4), text: "Feature", start: 19.04, end: 19.52)),
                .word(Word(id: WordID(number: 5), text: "is", start: 19.52, end: 19.68)),
                .word(Word(id: WordID(number: 6), text: "working", start: 19.72, end: 20.10)),
            ]
        )
        var edit = Edit()
        edit.main = [Clip(id: edit.makeClipID(), source: source, sourceIn: 8.0, sourceOut: 11.867),
                     Clip(id: edit.makeClipID(), source: source, sourceIn: 18.917, sourceOut: 22.0)]
        try edit.setSmoothJoin(true, for: edit.main[1].id)
        let join = try #require(joins(edit, transcripts: [transcript]).joins.first)
        #expect(join.seam == .tight)
        #expect(join.text == "our smooth cut feature is working")
        // Span starts at "cut"'s start (11.44 - 11.867 = -0.427) and ends at "Feature"'s end (19.52 - 18.917 = +0.603),
        // clamped at the midpoints with "smooth" and "is".
        #expect(join.spanRelativeToCut.start.isClose(to: 11.44 - 11.867))
        #expect(join.spanRelativeToCut.end.isClose(to: 19.52 - 18.917))
        #expect(join.bridgeRange.start.isClose(to: join.spanRelativeToCut.start - 0.01))
        #expect(join.bridgeRange.end.isClose(to: join.spanRelativeToCut.end + 0.01))
    }

    @Test func contextWindowSnapsOutwardToWholeWordBoundaries() throws {
        // Outgoing clip runs 0..6.0 (raw context start 3.0 falls inside "banana" 2.80..3.20 -> snaps to 2.75).
        // Incoming clip runs 8.0..14.0 (raw context end 11.0 falls inside "cherry" 10.85..11.25 -> snaps to 11.30).
        let transcript = Transcript(
            source: source, engine: "test", silenceDetector: "none", language: "en", audioDuration: 15,
            items: [
                .word(Word(id: WordID(number: 1), text: "banana", start: 2.80, end: 3.20)),
                .word(Word(id: WordID(number: 2), text: "apple", start: 5.50, end: 5.90)),
                .word(Word(id: WordID(number: 3), text: "orange", start: 8.10, end: 8.40)),
                .word(Word(id: WordID(number: 4), text: "cherry", start: 10.85, end: 11.25)),
            ]
        )
        var edit = Edit()
        edit.main = [Clip(id: edit.makeClipID(), source: source, sourceIn: 0, sourceOut: 6.0),
                     Clip(id: edit.makeClipID(), source: source, sourceIn: 8.0, sourceOut: 14.0)]
        try edit.setSmoothJoin(true, for: edit.main[1].id)
        let join = try #require(joins(edit, transcripts: [transcript]).joins.first)
        // Outgoing duration snapped from 3.0 to 3.25; incoming snapped from 3.0 to 3.30.
        #expect(join.outgoingWindow.duration.isClose(to: 3.25))
        #expect(join.incomingWindow.duration.isClose(to: 3.30))
        #expect(join.text == "banana apple orange cherry")
    }

    @Test func joinedTextNormalizesSentenceBoundaryWhilePreservingSpecialCapitals() {
        #expect(SmoothJoinPlan.joinedText(outgoing: ["smooth", "cut"], incoming: ["Feature", "works"]) == "smooth cut feature works")
        #expect(SmoothJoinPlan.joinedText(outgoing: ["smooth", "cut."], incoming: ["Feature", "works"]) == "smooth cut feature works")
        #expect(SmoothJoinPlan.joinedText(outgoing: ["why", "not?"], incoming: ["Because"]) == "why not? Because")
        #expect(SmoothJoinPlan.joinedText(outgoing: ["when"], incoming: ["I", "click"]) == "when I click")
        #expect(SmoothJoinPlan.joinedText(outgoing: ["when"], incoming: ["I'm", "ready"]) == "when I'm ready")
        #expect(SmoothJoinPlan.joinedText(outgoing: ["the"], incoming: ["API", "runs"]) == "the API runs")
        #expect(SmoothJoinPlan.joinedText(outgoing: ["in"], incoming: ["CueCan", "now"]) == "in CueCan now")
        #expect(SmoothJoinPlan.joinedText(outgoing: ["my"], incoming: ["Xcode", "build"], preservedTerms: ["Xcode"]) == "my Xcode build")
    }

    @Test func ineligibleOrVoicelessJoinsAreSkipped() throws {
        var edit = try smoothed()
        edit.main[0].sourceOut = edit.main[0].sourceIn + 0.3
        #expect(joins(edit).skipped[edit.main[1].id] == .ineligible(.tooShort(.tight)))
        var silent = project()
        silent.sources[0].tracks = []
        #expect(joins(try smoothed(), project: silent).skipped[edit.main[1].id] == .noVoice)
    }

    @Test func theKeyIsStableAndChangesWithWhatTheSeamIsMadeFrom() throws {
        let edit = try smoothed()
        let key = try #require(joins(edit).joins.first?.key)
        #expect(joins(edit).joins.first?.key == key)
        #expect(key.value.count == 64)

        var nudged = edit
        nudged.main[1].startNudge = 0.02
        #expect(joins(nudged).joins.first?.key != key)

        var weights = model
        weights.weightsVersion = "def"
        #expect(joins(edit, model: weights).joins.first?.key != key)
        var steps = model
        steps.steps = 16
        #expect(joins(edit, model: steps).joins.first?.key != key)

        var cleanup = edit
        cleanup.audio.set(SourceAudioSettings(cleanup: CleanupSettings(mode: .off, amount: 0)), for: source)
        #expect(joins(cleanup).joins.first?.key != key)

        let cleaned = URL(filePath: "/tmp/Smooth/audio/src_1-a.wav")
        #expect(joins(edit, primaryAudio: [source: cleaned]).joins.first?.key != key)
    }

    @Test func theLevelIsntInTheKey() throws {
        var edit = try smoothed()
        let key = try #require(joins(edit).joins.first?.key)
        edit.main[0].voiceLevel = -6
        edit.main[1].voiceLevel = 3
        #expect(joins(edit).joins.first?.key == key)
    }

    @Test func aFixChangesTheKey() throws {
        var edit = Edit()
        edit.main = [Clip(id: edit.makeClipID(), source: source, sourceIn: 0, sourceOut: 2.6),
                     Clip(id: edit.makeClipID(), source: source, sourceIn: 3.0, sourceOut: 7.0)]
        try edit.setSmoothJoin(true, for: edit.main[1].id)
        let key = try #require(joins(edit, transcripts: [talkingHead]).joins.first?.key)
        var next = 100
        try edit.fixWords(range(w(4), w(4)), as: "these", timings: nil, transcripts: TranscriptIndex([talkingHead]), nextWordNumber: &next)
        let fixed = try #require(joins(edit, transcripts: [talkingHead]).joins.first)
        #expect(fixed.text.contains("these"))
        #expect(fixed.key != key)
    }

    @Test func theBridgeSpansTheSeamAndHalfACrossfadeEachSide() {
        #expect(SmoothJoinSeam.short.bridgeRange.start.isClose(to: -0.16))
        #expect(SmoothJoinSeam.short.bridgeRange.end.isClose(to: 0.16))
        #expect(SmoothJoinSeam.long.bridgeRange.start.isClose(to: -0.26))
        #expect(SmoothJoinSeam.long.bridgeRange.end.isClose(to: 0.26))
        let asymmetric = SmoothJoinSeam.bridgeRange(forSpan: TimeRange(start: -0.4, end: 0.6))
        #expect(asymmetric.start.isClose(to: -0.41))
        #expect(asymmetric.end.isClose(to: 0.61))
    }

    // MARK: - The seam's mode

    @Test func theSeamModeRoundTripsAndIsKeptWhenTurnedOnAgain() throws {
        var edit = threeClips()
        let second = edit.main[1].id
        try edit.setSmoothJoin(.long, for: second)
        let text = String(decoding: try ProjectJSON.encoder.encode(edit), as: UTF8.self)
        #expect(text.contains(#""smoothJoin" : "500ms""#) || text.contains(#""smoothJoin":"500ms""#))
        #expect(try ProjectJSON.decoder.decode(Edit.self, from: Data(text.utf8)).main[1].smoothJoinSeam == .long)
        // On and off by the switch keeps the seam chosen while it's on.
        try edit.setSmoothJoin(true, for: second)
        #expect(edit.main[1].smoothJoinSeam == .long)
        try edit.setSmoothJoin(false, for: second)
        #expect(edit.main[1].smoothJoinSeam == nil)
        try edit.setSmoothJoin(true, for: second)
        #expect(edit.main[1].smoothJoinSeam == .tight)
    }

    @Test func aLongerSeamNeedsLongerClips() throws {
        var edit = threeClips()
        let second = edit.main[1].id
        edit.main[0].sourceOut = edit.main[0].sourceIn + 0.45
        try edit.setSmoothJoin(.tight, for: second)
        #expect(throws: EditError.cannotSmoothJoin(second, .tooShort(.long))) { try edit.setSmoothJoin(.long, for: second) }
        #expect(edit.main[1].smoothJoinSeam == .tight)
    }

    @Test func onlyTheLengthsOfferedAreSeams() {
        #expect(SmoothJoinSeam(milliseconds: 500) == .long)
        #expect(SmoothJoinSeam(milliseconds: 400) == nil)
        #expect(SmoothJoinSeam(milliseconds: 300.5) == nil)
    }

    @Test func theLengthChangesTheSpanAndTheKeyButNotTheCut() throws {
        var edit = try smoothed()
        let short = try #require(joins(edit).joins.first)
        let before = edit
        try edit.setSmoothJoin(.long, for: edit.main[1].id)
        edit.settleSmoothJoins(after: before)
        #expect(edit.main[1].smoothJoinSeam == .long)
        let long = try #require(joins(edit).joins.first)
        #expect(long.key != short.key)
        #expect(long.span.duration.isClose(to: 0.5))
        #expect(long.span.start.isClose(to: long.cutInWindow - 0.25))
        #expect(long.outgoingWindow == short.outgoingWindow)
    }

    // MARK: - The folder

    @Test func bridgesInstallResolveAndPrune() throws {
        let folder = try ProjectFolder.create(at: try makeTemporaryFolder().appending(path: "Bridges"), title: "Bridges")
        let keep = try #require(joins(try smoothed()).joins.first?.key)
        var steps = model
        steps.steps = 16
        let drop = try #require(joins(try smoothed(), model: steps).joins.first?.key)
        #expect(folder.existingBridgeURL(for: keep) == nil)
        for key in [keep, drop] {
            let temporary = try makeTemporaryFolder().appending(path: "bridge.wav")
            try Data("RIFF".utf8).write(to: temporary)
            try folder.installBridge(temporary, for: key)
        }
        #expect(folder.existingBridgeURL(for: keep) == folder.bridgeURL(for: keep))
        #expect(folder.pruneBridges(keeping: [keep]) == 1)
        #expect(folder.existingBridgeURL(for: keep) != nil)
        #expect(folder.existingBridgeURL(for: drop) == nil)

        #expect(folder.smoothCutModel() == nil)
        try folder.saveSmoothCutModel(model)
        #expect(folder.smoothCutModel() == model)
        // The model's record isn't a seam, so pruning leaves it.
        folder.pruneBridges(keeping: [])
        #expect(folder.smoothCutModel() == model)
    }
}
