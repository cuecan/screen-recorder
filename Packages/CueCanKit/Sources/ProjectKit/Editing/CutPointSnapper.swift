// Copyright (c) 2026 Jelled Media, LLC.
// Source-available (CueCan Source-Available License, see LICENSE): not open source; no reuse in other products.

import Foundation

/// Turns ranges of word and silence ids into source times that land in real silences.
///
/// Every pair of neighbouring items in a transcript has one boundary, and every cut between them happens
/// there, whichever side is kept. So cutting a range and then keeping it again puts back exactly what
/// was there. The boundary depends on what the two items are:
///
/// - **A word, then a silence:** ``SnapSettings/trailPad`` into the silence, so the word's tail fades out.
/// - **A silence, then a word:** ``SnapSettings/leadPad`` before the silence ends, so the word's first
///   sound isn't clipped.
/// - **Two words with no silence between them:** at the nearest dip in the voice's loudness before the
///   second word starts (``SoundEnvelope/isDip(_:depth:reach:)``, the dips the blade snaps to), when the
///   source's levels were measured. Between running words the gap is usually too short to count as a silence,
///   but it's still a dip. The search runs back from ``dipSlack`` past the second word's start, because the
///   timing model places starts well and only estimates ends (docs/decisions.md, 95), for up to
///   ``dipLookBack``. It never reaches back past ``dipSlack`` after the first word's start, so neighbouring
///   boundaries stay in order. With no dip there, or no levels, it's halfway between the first word's end and
///   the second's start: the least bad place left (docs/decisions.md, 101).
///
/// When a silence is shorter than the two pads together, both of its boundaries meet at one point,
/// splitting it in the pads' ratio. The word before keeps the larger share when its trail pad is the
/// larger, as it is by default, because a word's tail fades out more slowly than its start. Neighbouring
/// clips then share one edge instead of both playing part of the pause.
///
/// The silence's own times win over a word's aligned times, because the silence comes from the audio and
/// aligned times can be off.
public struct CutPointSnapper: Sendable {
    public let transcript: Transcript
    public let settings: SnapSettings
    /// The source's voice loudness, in source time, for finding the gap between running words. Nil when the
    /// levels haven't been measured: those boundaries are then the midpoint.
    public let envelope: SoundEnvelope?

    /// How far past the next word's start the search for a dip begins, in case that start is placed a little
    /// early, inside the gap before the word. A starting value, checked on 14 cuts from real takes (docs/audio-cut-smoothing-bakeoff-findings.md).
    /// AUTHOR'S TAKE NEEDED by ear on more.
    public static let dipSlack: TimeInterval = 0.03
    /// How far back from there to look for the dip. A starting value, like ``dipSlack``.
    public static let dipLookBack: TimeInterval = 0.3

    public init(transcript: Transcript, settings: SnapSettings = .default, envelope: SoundEnvelope? = nil) {
        self.transcript = transcript
        self.settings = settings
        self.envelope = envelope
    }

    private var items: [TranscriptItem] { transcript.items }

    /// The cut point between item `index - 1` and item `index`. Index 0 is the boundary before the first
    /// item, and `items.count` the boundary after the last.
    public func boundary(before index: Int) -> TimeInterval {
        precondition((0...items.count).contains(index), "Boundary index \(index) is outside the transcript.")
        let before = index > 0 ? items[index - 1] : nil
        let after = index < items.count ? items[index] : nil

        switch (before, after) {
        case (nil, nil):
            return 0
        case (nil, .silence(let silence)?):
            return silence.start
        case (nil, .word(let word)?):
            return max(0, word.start - settings.leadPad)
        case (.silence(let silence)?, nil):
            return silence.end
        case (.word(let word)?, nil):
            return min(transcript.audioDuration, word.end + settings.trailPad)
        case (.word?, .silence(let silence)?):
            return sharedEdge(in: silence) ?? min(silence.start + settings.trailPad, silence.end)
        case (.silence(let silence)?, .word?):
            return sharedEdge(in: silence) ?? max(silence.end - settings.leadPad, silence.start)
        case (.word(let first)?, .word(let second)?):
            return edge(between: first, and: second)
        case (.silence(let first)?, .silence(let second)?):
            return (first.end + second.start) / 2
        }
    }

    /// Where two running words are cut: the nearest dip before the second starts, else the midpoint. With levels,
    /// the edge stays between `dipSlack` after each word's start, so boundaries never cross even when the
    /// timing model gives a word only a few milliseconds.
    private func edge(between first: Word, and second: Word) -> TimeInterval {
        let midpoint = (first.end + second.start) / 2
        guard let envelope else { return midpoint }
        let earliest = first.start + Self.dipSlack
        let from = second.start + Self.dipSlack
        let within = min(Self.dipLookBack, from - earliest)
        if within > 0, let dip = envelope.nearestDip(from: from, forward: false, within: within) {
            return dip
        }
        return min(max(midpoint, earliest), from)
    }

    /// Where both boundaries of a silence too short for both pads meet, or nil when the pads fit.
    private func sharedEdge(in silence: Silence) -> TimeInterval? {
        let pads = settings.leadPad + settings.trailPad
        guard silence.duration < pads else { return nil }
        return silence.start + silence.duration * settings.trailPad / pads
    }

    /// The positions of a range's first and last items, checking that both are in this transcript and in
    /// spoken order.
    public func indices(of range: ItemRange) throws(EditError) -> ClosedRange<Int> {
        guard let first = transcript.index(of: range.first) else {
            throw .unknownItem(range.first)
        }
        guard let last = transcript.index(of: range.last) else {
            throw .unknownItem(range.last)
        }
        guard first <= last else {
            throw .rangeOutOfOrder(range)
        }
        return first...last
    }

    /// The source time a range of items covers: from the boundary before its first item to the boundary
    /// after its last. Keeping the range plays this, and cutting the range takes this out. It's empty when
    /// padding leaves nothing, such as for a silence shorter than the two pads.
    public func timeRange(for range: ItemRange) throws(EditError) -> TimeRange {
        let indices = try indices(of: range)
        let start = boundary(before: indices.lowerBound)
        let end = boundary(before: indices.upperBound + 1)
        return TimeRange(start: start, end: max(start, end))
    }
}
