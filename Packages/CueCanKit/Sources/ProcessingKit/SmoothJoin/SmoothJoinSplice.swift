// Copyright (c) 2026 Jelled Media, LLC.
// Source-available (CueCan Source-Available License, see LICENSE): not open source; no reuse in other products.

import Foundation
import ProjectKit

/// Cuts a smoothed cut's seam out of the model's whole window, the way the bake-off spliced every AI span
/// (docs/audio-cut-smoothing-bakeoff-findings.md; `scripts/cut-smoothing-bakeoff/infill.py`, `splice_span`):
///
/// - lined up with the real voice by cross-correlation on the 200 ms either side of the span, within ±5 ms;
/// - gain-matched to that real voice;
/// - kept from half a crossfade before the span to half a crossfade after it (``SmoothJoinSeam/bridgeRange``),
///   so the composition crossfades it with the real voice centred on each edge of the span.
///
/// The bake-off crossfaded with equal-power curves; the composition's volume ramps are linear, which keeps
/// the sum steady for two lined-up copies of the same voice. Whether that's audible is AUTHOR'S TAKE NEEDED.
public enum SmoothJoinSplice {
    public struct Result: Equatable, Sendable {
        /// The seam: the span and half a crossfade either side (``SmoothJoinSeam/bridgeRange``), at the window's rate.
        public var samples: [Float]
        /// How far the model's output was shifted to line up, in samples, and the gain applied, in dB.
        public var lag: Int
        public var gainDB: Double
        /// How well each side lined up, from −1 to 1.
        public var correlationBefore: Double
        public var correlationAfter: Double
    }

    /// - Parameters:
    ///   - original: The window as it plays, the plain cut included, at `rate`.
    ///   - generated: The model's whole window, at the same rate and on the same timeline.
    ///   - span: The regenerated span, in seconds from the window's start.
    public static func bridge(original: [Float], generated: [Float], span: TimeRange, rate: Double) -> Result {
        func samples(_ seconds: TimeInterval) -> Int { Int((seconds * rate).rounded()) }
        let start = samples(span.start)
        let end = samples(span.end)
        let fade = samples(SmoothJoinPlan.crossfade)
        let half = fade / 2
        let anchor = samples(SmoothJoinPlan.anchor)
        let before = (max(0, start - anchor - half), max(0, start - half))
        let after = (min(original.count, end + half), min(original.count, end + half + anchor))

        let (lagBefore, scoreBefore) = bestLag(original, generated, before, limit: samples(SmoothJoinPlan.maximumLag))
        let (lagAfter, scoreAfter) = bestLag(original, generated, after, limit: samples(SmoothJoinPlan.maximumLag))
        let lag = scoreBefore >= scoreAfter ? lagBefore : lagAfter

        let real = Array(original[before.0..<before.1]) + Array(original[after.0..<after.1])
        let made = slice(generated, from: before.0 + lag, to: before.1 + lag) + slice(generated, from: after.0 + lag, to: after.1 + lag)
        var gainDB = decibels(rms(real)) - decibels(rms(made))
        if !gainDB.isFinite { gainDB = 0 }
        let gain = Float(pow(10, gainDB / 20))
        let seam = slice(generated, from: start - half + lag, to: end + (fade - half) + lag).map { $0 * gain }
        return Result(samples: seam, lag: lag, gainDB: gainDB, correlationBefore: scoreBefore, correlationAfter: scoreAfter)
    }

    /// The shift of `generated` within ±`limit` samples that best matches `original` over `range`, and how well.
    static func bestLag(_ original: [Float], _ generated: [Float], _ range: (Int, Int), limit: Int) -> (Int, Double) {
        let reference = Array(original[range.0..<range.1])
        guard !reference.isEmpty else { return (0, -.infinity) }
        let referenceNorm = norm(reference)
        var best = 0
        var bestScore = -Double.infinity
        for lag in -limit...limit {
            let from = range.0 + lag
            let to = range.1 + lag
            guard from >= 0, to <= generated.count else { continue }
            var dot = 0.0
            var energy = 0.0
            for index in 0..<reference.count {
                let value = Double(generated[from + index])
                dot += Double(reference[index]) * value
                energy += value * value
            }
            let score = dot / (energy.squareRoot() * referenceNorm + 1e-12)
            if score > bestScore {
                best = lag
                bestScore = score
            }
        }
        return (best, bestScore)
    }

    /// Samples `from..<to`, with silence wherever that runs past either end.
    static func slice(_ samples: [Float], from: Int, to: Int) -> [Float] {
        guard to > from else { return [] }
        return (from..<to).map { $0 >= 0 && $0 < samples.count ? samples[$0] : 0 }
    }

    private static func norm(_ samples: [Float]) -> Double {
        samples.reduce(0) { $0 + Double($1) * Double($1) }.squareRoot()
    }

    private static func rms(_ samples: [Float]) -> Double {
        guard !samples.isEmpty else { return 0 }
        return (samples.reduce(0) { $0 + Double($1) * Double($1) } / Double(samples.count)).squareRoot()
    }

    private static func decibels(_ value: Double) -> Double { 20 * log10(value) }

    /// The plain cut, as the composition plays it into a seam's window: the voice before the cut fading out
    /// over ``SmoothJoinPlan/plainJoinFade``, then the voice after it fading in.
    public static func plainJoin(_ outgoing: [Float], _ incoming: [Float], rate: Double) -> [Float] {
        let fade = Int((SmoothJoinPlan.plainJoinFade * rate).rounded())
        var first = outgoing
        var second = incoming
        for index in 0..<min(fade, first.count) {
            first[first.count - 1 - index] *= Float(index) / Float(fade)
        }
        for index in 0..<min(fade, second.count) {
            second[index] *= Float(index) / Float(fade)
        }
        return first + second
    }
}
