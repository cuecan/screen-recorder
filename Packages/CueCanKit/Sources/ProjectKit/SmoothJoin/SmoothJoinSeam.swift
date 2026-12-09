// Copyright (c) 2026 Jelled Media, LLC.
// Source-available (CueCan Source-Available License, see LICENSE): not open source; no reuse in other products.

import Foundation

/// How a smoothed cut picks the span to regenerate around the cut (docs/decisions.md, 102).
///
/// - ``tight`` is the default: the bake-off's tight word-aligned span, covering the last word before the cut
///   and the first word after it so the splice edges land between words rather than mid-vowel, and falling
///   back to 300 ms centred on the cut when a side has no transcript words.
/// - ``short`` and ``long`` are fixed spans centred on the cut (300 ms and 500 ms).
public enum SmoothJoinSeam: String, Codable, CaseIterable, Sendable {
    case tight
    case short = "300ms"
    case long = "500ms"

    /// What a cut starts with: the bake-off's tight word-aligned span.
    public static let standard = SmoothJoinSeam.tight

    /// Fixed duration in seconds for centred ms seams, or nil for ``tight`` whose span follows the words.
    public var fixedSeconds: TimeInterval? {
        switch self {
        case .tight: nil
        case .short: 0.3
        case .long: 0.5
        }
    }

    /// Plain name for UI and messages.
    public var label: String {
        switch self {
        case .tight: "tight"
        case .short: "300 ms"
        case .long: "500 ms"
        }
    }

    /// The shortest clip either side: enough room for a seam, its crossfade and the 200 ms of real voice it's
    /// lined up and gain-matched on. 0.4 s for tight and 300 ms, 0.5 s for 500 ms.
    public var minimumClip: TimeInterval {
        switch self {
        case .tight, .short: 0.4
        case .long: 0.5
        }
    }

    /// Where a seam's file plays, relative to the cut: the regenerated span and half a crossfade each side.
    public static func bridgeRange(forSpan spanRelativeToCut: TimeRange) -> TimeRange {
        let half = SmoothJoinPlan.crossfade / 2
        return TimeRange(start: spanRelativeToCut.start - half, end: spanRelativeToCut.end + half)
    }

    /// Where a fixed-length seam's file plays, relative to the cut. Only defined for fixed seams; falls back
    /// to 300 ms for ``tight`` when no word-aligned span is known.
    public var bridgeRange: TimeRange {
        let half = (fixedSeconds ?? 0.3) / 2
        return Self.bridgeRange(forSpan: TimeRange(start: -half, end: half))
    }

    /// A fixed seam from milliseconds, or nil when it isn't one of the fixed lengths offered.
    public init?(milliseconds: Double) {
        guard milliseconds.isFinite else { return nil }
        switch milliseconds {
        case 300: self = .short
        case 500: self = .long
        default: return nil
        }
    }
}
