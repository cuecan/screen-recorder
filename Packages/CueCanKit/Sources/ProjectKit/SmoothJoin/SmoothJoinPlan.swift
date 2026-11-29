import Foundation

/// The smoothed cuts of an edit, worked out the same way for the composition and for the helper that makes
/// their seams (docs/decisions.md, 102).
///
/// Each cut is made into a window of the voice that plays: up to ``Edit/smoothJoinContext`` of the clip
/// before the cut and of the clip after it, joined. A ``seamSeconds`` span centred on the cut is regenerated,
/// conditioned on the real voice either side and the words said in the window, and ``bridgeRange`` of it
/// replaces the voice there. The timeline keeps its length, so the picture stays in sync.
public enum SmoothJoinPlan {
    /// How long the fade out and back in at a plain cut lasts, in the composition and in the window a seam is
    /// made from. A starting value: long enough to stop a click, too short to hear as a dip (TEST NEEDED by ear).
    public static let plainJoinFade: TimeInterval = 0.004
    /// The span regenerated, centred on the cut. Picked by ear in the bake-off's second round
    /// (docs/audio-cut-smoothing-bakeoff-findings.md, "Round 2").
    public static let seamSeconds: TimeInterval = 0.30
    /// The crossfade at each edge of the seam, centred on the edge. The bake-off's splice.
    public static let crossfade: TimeInterval = 0.020
    /// How much real voice either side of the seam the seam is lined up and gain-matched on. The bake-off's.
    public static let anchor: TimeInterval = 0.200
    /// How far the seam may be shifted to line up with the real voice. The bake-off's.
    public static let maximumLag: TimeInterval = 0.005

    /// Where the seam's file plays, relative to the cut: the seam and half a crossfade each side.
    public static var bridgeRange: TimeRange {
        let half = seamSeconds / 2 + crossfade / 2
        return TimeRange(start: -half, end: half)
    }

    /// One smoothed cut that can be made.
    public struct Join: Equatable, Sendable {
        /// The clip the cut leads into, which carries ``Clip/smoothJoin``, and the clip before it.
        public let clip: ClipID
        public let outgoing: ClipID
        /// Where the cut is on the edited timeline.
        public let time: TimeInterval
        /// The voice either side: the file that plays and the stretch of it in the window. The window is
        /// `outgoingWindow` then `incomingWindow`, and the cut sits `outgoingWindow.duration` into it.
        public let outgoingFile: URL
        public let outgoingWindow: TimeRange
        public let incomingFile: URL
        public let incomingWindow: TimeRange
        /// The words said in the window, as the transcript reads them with fixes and spellings.
        public let text: String
        public let key: SmoothJoinKey

        /// Where the cut is in the window, in seconds from its start.
        public var cutInWindow: TimeInterval { outgoingWindow.duration }
        /// The span to regenerate, in seconds from the window's start.
        public var span: TimeRange {
            TimeRange(start: cutInWindow - SmoothJoinPlan.seamSeconds / 2, end: cutInWindow + SmoothJoinPlan.seamSeconds / 2)
        }
    }

    /// Why a clip's cut is smoothed but plays plain.
    public enum Skip: Equatable, Sendable {
        case ineligible(SmoothJoinProblem)
        /// One side has no voice to smooth, or its voice isn't lined up with the clip's picture.
        case noVoice
    }

    /// Every cut the edit smooths, and why any of them can't be made.
    ///
    /// - Parameter primaryAudio: The voice each source plays, as ``RenderInputs`` resolves it: the cleaned
    ///   voice, or the recording.
    public static func joins(
        project: Project,
        edit: Edit,
        transcripts: TranscriptIndex,
        spellings: [SourceID: VocabularySpellings],
        primaryAudio: [SourceID: URL],
        folder: URL,
        model: SmoothCutModel
    ) -> (joins: [Join], skipped: [ClipID: Skip]) {
        let clock = SourceClock(project: project)
        let placements = edit.placements
        var joins: [Join] = []
        var skipped: [ClipID: Skip] = [:]
        var texts: [SourceID: [WordID: String]] = [:]
        for (index, clip) in edit.main.enumerated() where clip.smoothJoin {
            if let problem = edit.smoothJoinProblem(at: index, checkingLength: true) {
                skipped[clip.id] = .ineligible(problem)
                continue
            }
            let previous = edit.main[index - 1]
            guard let outVoice = project.voice(of: previous, clock: clock), let inVoice = project.voice(of: clip, clock: clock) else {
                skipped[clip.id] = .noVoice
                continue
            }
            let outRange = outVoice.fileRange
            let inRange = inVoice.fileRange
            let outWindow = TimeRange(start: max(outRange.start, outRange.end - Edit.smoothJoinContext), end: outRange.end)
            let inWindow = TimeRange(start: inRange.start, end: min(inRange.end, inRange.start + Edit.smoothJoinContext))
            // The words come from each clip's own transcript, timed in its own source.
            let outPlayed = previous.playedRange
            let inPlayed = clip.playedRange
            let outWords = words(of: previous, in: TimeRange(start: outPlayed.end - outWindow.duration, end: outPlayed.end),
                                 edit: edit, transcripts: transcripts, spellings: spellings, texts: &texts)
            let inWords = words(of: clip, in: TimeRange(start: inPlayed.start, end: inPlayed.start + inWindow.duration),
                                edit: edit, transcripts: transcripts, spellings: spellings, texts: &texts)
            let text = (outWords + inWords).joined(separator: " ")
            let outFile = outVoice.file(primaryAudio: primaryAudio, folder: folder)
            let inFile = inVoice.file(primaryAudio: primaryAudio, folder: folder)
            let key = SmoothJoinKey(
                model: model,
                seamSeconds: seamSeconds,
                outgoing: .init(source: outVoice.source.id, track: outVoice.track.kind, file: outFile.lastPathComponent, fileRange: outWindow,
                                settings: edit.audio.settings(for: outVoice.source.id)),
                incoming: .init(source: inVoice.source.id, track: inVoice.track.kind, file: inFile.lastPathComponent, fileRange: inWindow,
                                settings: edit.audio.settings(for: inVoice.source.id)),
                text: text
            )
            joins.append(Join(clip: clip.id, outgoing: previous.id, time: placements[index].timeline.start,
                              outgoingFile: outFile, outgoingWindow: outWindow, incomingFile: inFile, incomingWindow: inWindow,
                              text: text, key: key))
        }
        return (joins, skipped)
    }

    /// The words a clip plays within a stretch of its source time: those whose middle falls inside it.
    private static func words(of clip: Clip, in range: TimeRange, edit: Edit, transcripts: TranscriptIndex,
                              spellings: [SourceID: VocabularySpellings], texts: inout [SourceID: [WordID: String]]) -> [String] {
        guard let transcript = transcripts[clip.source] else { return [] }
        if texts[clip.source] == nil { texts[clip.source] = edit.exportTexts(of: transcript, spellings: spellings[clip.source]) }
        let played = clip.playedRange
        return transcript.words.compactMap { word in
            let middle = (word.start + word.end) / 2
            guard middle >= max(range.start, played.start), middle < min(range.end, played.end) else { return nil }
            let text = texts[clip.source]?[word.id] ?? word.text
            return text.isEmpty ? nil : text
        }
    }
}
