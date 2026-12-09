// Copyright (c) 2026 Jelled Media, LLC.
// Source-available (CueCan Source-Available License, see LICENSE): not open source; no reuse in other products.

import Foundation

/// The smoothed cuts of an edit, worked out the same way for the composition and for the helper that makes
/// their seams (docs/decisions.md, 102).
///
/// Each cut is made into a window of the voice that plays: up to ``Edit/smoothJoinContext`` of the clip
/// before the cut and of the clip after it (snapped outward to whole word boundaries when transcribed),
/// joined. A span across the cut—by default the bake-off's tight span covering the last word before the cut
/// and the first word after it—is regenerated, conditioned on the real voice either side and the words said
/// in the window, and its ``Join/bridgeRange`` replaces the voice there. The timeline keeps its length, so
/// the picture stays in sync.
public enum SmoothJoinPlan {
    /// How long the fade out and back in at a plain cut lasts, in the composition and in the window a seam is
    /// made from. A starting value: long enough to stop a click, too short to hear as a dip (TEST NEEDED by ear).
    public static let plainJoinFade: TimeInterval = 0.004
    /// The crossfade at each edge of the seam, centred on the edge. The bake-off's splice.
    public static let crossfade: TimeInterval = 0.020
    /// How much real voice either side of the seam the seam is lined up and gain-matched on. The bake-off's.
    public static let anchor: TimeInterval = 0.200
    /// How far the seam may be shifted to line up with the real voice. The bake-off's.
    public static let maximumLag: TimeInterval = 0.005
    /// How far before the tight span's first word and after its last the mask extends, when a pause allows.
    /// Matches the bake-off's `SPAN_EDGE`.
    public static let tightSpanEdge: TimeInterval = 0.040
    /// Margin added when snapping the conditioning window's outer edges out of a word (`build_cuts.py`).
    static let contextSnapMargin: TimeInterval = 0.050
    /// Real voice kept outside a word-aligned span on each side for the crossfade and the 200 ms anchor.
    static let anchorMargin: TimeInterval = anchor + crossfade / 2 + 0.010
    /// Hard cap per side for a word-aligned span so cutting inside a long silence never masks several seconds.
    static let maximumTightSide: TimeInterval = 1.2
    /// Minimum half-span on either side of the cut so the crossfade and smoother tail always fit cleanly.
    static let minimumSide: TimeInterval = crossfade / 2 + 0.040
    /// Half-span used on a side when ``SmoothJoinSeam/tight`` has no transcript word on that side.
    static let fallbackHalfSpan: TimeInterval = 0.150

    /// One smoothed cut that can be made.
    public struct Join: Equatable, Sendable {
        /// The clip the cut leads into, which carries ``Clip/smoothJoin``, and the clip before it.
        public let clip: ClipID
        public let outgoing: ClipID
        /// Where the cut is on the edited timeline.
        public let time: TimeInterval
        /// The seam mode that chose ``spanRelativeToCut``.
        public let seam: SmoothJoinSeam
        /// The regenerated span relative to the cut (`start < 0 < end`), in seconds.
        public let spanRelativeToCut: TimeRange
        /// The voice either side: the file that plays and the stretch of it in the window. The window is
        /// `outgoingWindow` then `incomingWindow`, and the cut sits `outgoingWindow.duration` into it.
        public let outgoingFile: URL
        public let outgoingWindow: TimeRange
        public let incomingFile: URL
        public let incomingWindow: TimeRange
        /// The words said in the window, as the transcript reads them with fixes and spellings, joined as one
        /// continuous sentence across the cut.
        public let text: String
        public let key: SmoothJoinKey

        /// Where the cut is in the window, in seconds from its start.
        public var cutInWindow: TimeInterval { outgoingWindow.duration }
        /// The span to regenerate, in seconds from the window's start.
        public var span: TimeRange {
            TimeRange(start: cutInWindow + spanRelativeToCut.start, end: cutInWindow + spanRelativeToCut.end)
        }
        /// Where the seam's file plays relative to the cut: the regenerated span and half a crossfade each side.
        public var bridgeRange: TimeRange {
            SmoothJoinSeam.bridgeRange(forSpan: spanRelativeToCut)
        }
    }

    /// Why a clip's cut is smoothed but plays plain.
    public enum Skip: Equatable, Sendable {
        case ineligible(SmoothJoinProblem)
        /// One side has no voice to smooth, or its voice isn't lined up with the clip's picture.
        case noVoice
    }

    /// A spoken word timed inside the joined window.
    private struct WindowWord {
        var text: String
        var start: TimeInterval
        var end: TimeInterval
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
        let preservedTerms = Set(project.vocabulary.flatMap { $0.split(whereSeparator: \.isWhitespace).map(String.init) })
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
            let outPlayed = previous.playedRange
            let inPlayed = clip.playedRange
            let outStart = snapWindowStart(in: transcripts[previous.source], clipStart: outPlayed.start,
                                           target: max(outPlayed.start, outPlayed.end - Edit.smoothJoinContext))
            let inEnd = snapWindowEnd(in: transcripts[clip.source], clipEnd: inPlayed.end,
                                      target: min(inPlayed.end, inPlayed.start + Edit.smoothJoinContext))
            let outRange = outVoice.fileRange
            let inRange = inVoice.fileRange
            let outWindow = TimeRange(start: max(outRange.start, outRange.end - (outPlayed.end - outStart)), end: outRange.end)
            let inWindow = TimeRange(start: inRange.start, end: min(inRange.end, inRange.start + (inEnd - inPlayed.start)))
            let cutInWindow = outWindow.duration

            // The words come from each clip's own transcript, timed in its own source and projected into the window.
            let outSourceWindow = TimeRange(start: outPlayed.end - outWindow.duration, end: outPlayed.end)
            let inSourceWindow = TimeRange(start: inPlayed.start, end: inPlayed.start + inWindow.duration)
            let outWords = windowWords(of: previous, in: outSourceWindow, windowOrigin: outSourceWindow.start, windowOffset: 0,
                                       edit: edit, transcripts: transcripts, spellings: spellings, texts: &texts)
            let inWords = windowWords(of: clip, in: inSourceWindow, windowOrigin: inSourceWindow.start, windowOffset: cutInWindow,
                                      edit: edit, transcripts: transcripts, spellings: spellings, texts: &texts)
            let text = joinedText(outgoing: outWords.map(\.text), incoming: inWords.map(\.text), preservedTerms: preservedTerms)

            let seam = clip.smoothJoinSeam ?? .standard
            let previousAlsoSmoothed = previous.smoothJoin
            let nextAlsoSmoothed = index + 1 < edit.main.count && edit.main[index + 1].smoothJoin
            let spanRelative = spanRelativeToCut(
                seam: seam,
                outWords: outWords,
                inWords: inWords,
                cutInWindow: cutInWindow,
                outWindowDuration: outWindow.duration,
                inWindowDuration: inWindow.duration,
                previousDuration: previous.duration,
                incomingDuration: clip.duration,
                previousAlsoSmoothed: previousAlsoSmoothed,
                nextAlsoSmoothed: nextAlsoSmoothed
            )

            let outFile = outVoice.file(primaryAudio: primaryAudio, folder: folder)
            let inFile = inVoice.file(primaryAudio: primaryAudio, folder: folder)
            let key = SmoothJoinKey(
                model: model,
                span: spanRelative,
                outgoing: .init(source: outVoice.source.id, track: outVoice.track.kind, file: outFile.lastPathComponent, fileRange: outWindow,
                                settings: edit.audio.settings(for: outVoice.source.id)),
                incoming: .init(source: inVoice.source.id, track: inVoice.track.kind, file: inFile.lastPathComponent, fileRange: inWindow,
                                settings: edit.audio.settings(for: inVoice.source.id)),
                text: text
            )
            joins.append(Join(clip: clip.id, outgoing: previous.id, time: placements[index].timeline.start, seam: seam,
                              spanRelativeToCut: spanRelative, outgoingFile: outFile, outgoingWindow: outWindow,
                              incomingFile: inFile, incomingWindow: inWindow, text: text, key: key))
        }
        return (joins, skipped)
    }

    /// Moves a conditioning window's start out of any word it falls inside, so the window holds whole words.
    private static func snapWindowStart(in transcript: Transcript?, clipStart: TimeInterval, target: TimeInterval) -> TimeInterval {
        guard target > clipStart, let transcript else { return target }
        for word in transcript.words where word.start < target && target < word.end {
            return max(clipStart, word.start - contextSnapMargin)
        }
        return target
    }

    /// Moves a conditioning window's end out of any word it falls inside, so the window holds whole words.
    private static func snapWindowEnd(in transcript: Transcript?, clipEnd: TimeInterval, target: TimeInterval) -> TimeInterval {
        guard target < clipEnd, let transcript else { return target }
        for word in transcript.words where word.start < target && target < word.end {
            return min(clipEnd, word.end + contextSnapMargin)
        }
        return target
    }

    /// The words a clip plays within a stretch of its source time, timed in the joined window.
    private static func windowWords(
        of clip: Clip,
        in range: TimeRange,
        windowOrigin: TimeInterval,
        windowOffset: TimeInterval,
        edit: Edit,
        transcripts: TranscriptIndex,
        spellings: [SourceID: VocabularySpellings],
        texts: inout [SourceID: [WordID: String]]
    ) -> [WindowWord] {
        guard let transcript = transcripts[clip.source] else { return [] }
        if texts[clip.source] == nil { texts[clip.source] = edit.exportTexts(of: transcript, spellings: spellings[clip.source]) }
        let played = clip.playedRange
        let lower = max(range.start, played.start)
        let upper = min(range.end, played.end)
        return transcript.words.compactMap { word in
            let middle = (word.start + word.end) / 2
            guard middle >= lower, middle < upper else { return nil }
            let text = texts[clip.source]?[word.id] ?? word.text
            guard !text.isEmpty else { return nil }
            let start = max(lower, word.start) - windowOrigin + windowOffset
            let end = min(upper, word.end) - windowOrigin + windowOffset
            return WindowWord(text: text, start: start, end: max(start, end))
        }
    }

    /// Joins outgoing and incoming words into one continuous sentence across the cut: strips a trailing period
    /// on the outgoing side and lowercases a fresh-sentence capital on the incoming side (leaving "I", acronyms,
    /// mixed case and vocabulary terms alone).
    static func joinedText(outgoing: [String], incoming: [String], preservedTerms: Set<String> = []) -> String {
        var left = outgoing
        var right = incoming
        var keepsBoundaryCapital = false
        if var last = left.last {
            let trimmed = last.trimmingCharacters(in: CharacterSet(charactersIn: "\"”’')]}"))
            if trimmed.hasSuffix("?") || trimmed.hasSuffix("!") {
                keepsBoundaryCapital = true
            } else if last.hasSuffix("."), !last.hasSuffix("..") {
                last.removeLast()
                left[left.count - 1] = last
            }
        }
        if !left.isEmpty, !keepsBoundaryCapital, let first = right.first {
            right[0] = lowercasedSentenceStart(first, preservedTerms: preservedTerms)
        }
        return (left + right).filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// Lowercases the leading character when `word` looks like an ordinary sentence-initial capital rather than
    /// "I", an acronym, mixed case, or a project vocabulary term.
    private static func lowercasedSentenceStart(_ word: String, preservedTerms: Set<String>) -> String {
        guard let first = word.first, first.isUppercase else { return word }
        let letters = word.filter(\.isLetter)
        guard letters.count > 1 else { return word } // Preserves "I" and single-letter initials.
        // Preserves contractions like "I'm", "I'll", "I've", "I'd".
        if first == "I" {
            let second = word[word.index(after: word.startIndex)]
            if second == "'" || second == "’" { return word }
        }
        // Preserves acronyms ("API") and mixed-case names ("CueCan", "iPhone", "MacBook").
        let restLetters = letters.dropFirst()
        guard restLetters.allSatisfy(\.isLowercase) else { return word }
        // Preserves project vocabulary terms (comparing stripped of trailing punctuation).
        let bare = word.trimmingCharacters(in: .punctuationCharacters)
        if preservedTerms.contains(bare) || preservedTerms.contains(word) { return word }
        return first.lowercased() + word.dropFirst()
    }

    /// The regenerated span relative to the cut (`start < 0 < end`): either the bake-off's tight span
    /// (last word before the cut through first word after it) or a fixed centred span.
    private static func spanRelativeToCut(
        seam: SmoothJoinSeam,
        outWords: [WindowWord],
        inWords: [WindowWord],
        cutInWindow: TimeInterval,
        outWindowDuration: TimeInterval,
        inWindowDuration: TimeInterval,
        previousDuration: TimeInterval,
        incomingDuration: TimeInterval,
        previousAlsoSmoothed: Bool,
        nextAlsoSmoothed: Bool
    ) -> TimeRange {
        if let fixed = seam.fixedSeconds {
            return TimeRange(start: -fixed / 2, end: fixed / 2)
        }
        var maxBefore = min(maximumTightSide, outWindowDuration - anchorMargin)
        if previousAlsoSmoothed { maxBefore = min(maxBefore, previousDuration / 2 - 0.05) }
        maxBefore = max(minimumSide, maxBefore)

        var maxAfter = min(maximumTightSide, inWindowDuration - anchorMargin)
        if nextAlsoSmoothed { maxAfter = min(maxAfter, incomingDuration / 2 - 0.05) }
        maxAfter = max(minimumSide, maxAfter)

        let beforeCut: TimeInterval
        if let lastA = outWords.last {
            var start = lastA.start - tightSpanEdge
            if outWords.count >= 2 {
                start = max(start, (outWords[outWords.count - 2].end + lastA.start) / 2)
            }
            beforeCut = min(max(cutInWindow - start, minimumSide), maxBefore)
        } else {
            beforeCut = min(fallbackHalfSpan, maxBefore)
        }

        let afterCut: TimeInterval
        if let firstB = inWords.first {
            var end = firstB.end + tightSpanEdge
            if inWords.count >= 2 {
                end = min(end, (firstB.end + inWords[1].start) / 2)
            }
            afterCut = min(max(end - cutInWindow, minimumSide), maxAfter)
        } else {
            afterCut = min(fallbackHalfSpan, maxAfter)
        }

        return TimeRange(start: -beforeCut, end: afterCut)
    }
}
