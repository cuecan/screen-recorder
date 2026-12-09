// Copyright (c) 2026 Jelled Media, LLC.
// Source-available (CueCan Source-Available License, see LICENSE): not open source; no reuse in other products.

import CryptoKit
import Foundation

/// The model and settings the smoothed cuts were last made with: `audio/bridges/model.json`.
///
/// The helper that makes the seams writes it once a pass has made every seam with this model, so the preview
/// and export switch from one model's seams to the next's all at once. Without it, no seam is played.
public struct SmoothCutModel: Codable, Equatable, Sendable {
    /// A fingerprint of the weights, from the model helper (`cuecan-ml inspect-model`). New weights make new
    /// seams.
    public var weightsVersion: String
    /// Steps of the sampler, and its guidance and sway.
    public var steps: Int
    public var cfgStrength: Double
    public var swayCoef: Double

    public init(weightsVersion: String, steps: Int, cfgStrength: Double, swayCoef: Double) {
        self.weightsVersion = weightsVersion
        self.steps = steps
        self.cfgStrength = cfgStrength
        self.swayCoef = swayCoef
    }
}

/// The name of one smoothed cut's seam in `audio/bridges/`: a SHA-256 of everything the seam is made from.
///
/// Anything that changes what would be made changes the key, so a seam is never played for a cut it wasn't
/// made for: the model and its settings, the voice files and the stretch of each either side of the cut,
/// the words said there (with fixes and spellings), and each mic's Cleanup and Voice. Each clip's level is
/// left out on purpose: the composition applies it across the seam, so a level change needs no new seam.
public struct SmoothJoinKey: Hashable, Sendable, CustomStringConvertible {
    /// Lowercase hexadecimal.
    public let value: String

    /// One side of the cut, as the key sees it.
    public struct Side: Equatable, Sendable {
        public var source: SourceID
        public var track: SourceTrack.Kind
        /// The voice file's name: a cleaned voice's name is unique to the cleaning that made it.
        public var file: String
        /// The stretch of the file the seam is conditioned on.
        public var fileRange: TimeRange
        public var settings: SourceAudioSettings

        public init(source: SourceID, track: SourceTrack.Kind, file: String, fileRange: TimeRange, settings: SourceAudioSettings) {
            self.source = source
            self.track = track
            self.file = file
            self.fileRange = fileRange
            self.settings = settings
        }
    }

    public init(model: SmoothCutModel, span: TimeRange, outgoing: Side, incoming: Side, text: String) {
        // A version line first, so changing what goes in makes every key new.
        var lines = ["cuecan-smooth-join 2"]
        func number(_ value: Double) -> String { String(format: "%.6f", value) }
        lines.append("weights \(model.weightsVersion)")
        lines.append("sampler \(model.steps) \(number(model.cfgStrength)) \(number(model.swayCoef))")
        lines.append("span \(number(span.start)) \(number(span.end))")
        for (name, side) in [("out", outgoing), ("in", incoming)] {
            let settings = side.settings
            lines.append("\(name) \(side.source) \(side.track.rawValue) \(side.file)")
            lines.append("\(name) \(number(side.fileRange.start)) \(number(side.fileRange.end))")
            lines.append("\(name) \(settings.cleanup.mode.rawValue) \(number(settings.cleanup.amount)) \(settings.voice.preset.rawValue) \(number(settings.voice.amount))")
        }
        lines.append("text \(text)")
        let digest = SHA256.hash(data: Data(lines.joined(separator: "\n").utf8))
        value = digest.map { String(format: "%02x", $0) }.joined()
    }

    public var description: String { value }
}
