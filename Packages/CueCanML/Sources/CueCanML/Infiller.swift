// Copyright (c) 2026 Jelled Media, LLC.
// Source-available (CueCan Source-Available License, see LICENSE): not open source; no reuse in other products.

import Foundation
import MLX
import MLXRandom

/// One span to regenerate in a window of speech.
public struct InfillRequest: Sendable {
    /// The window, 24 kHz mono.
    public var audio: [Float]
    /// The window's whole transcript.
    public var text: String
    /// The span to regenerate, in seconds from the window's start.
    public var spanStart: Double
    public var spanEnd: Double
    public var seed: UInt64
    public var steps: Int
    public var cfgStrength: Float
    public var swayCoef: Float

    public init(
        audio: [Float], text: String, spanStart: Double, spanEnd: Double, seed: UInt64, steps: Int,
        cfgStrength: Float, swayCoef: Float
    ) {
        self.audio = audio
        self.text = text
        self.spanStart = spanStart
        self.spanEnd = spanEnd
        self.seed = seed
        self.steps = steps
        self.cfgStrength = cfgStrength
        self.swayCoef = swayCoef
    }
}

/// The regenerated window.
public struct InfillResult: Sendable {
    /// The whole window through the vocoder, 24 kHz: real speech outside the span, the model's inside.
    public var samples: [Float]
    /// The span as the mel frames placed it, in seconds.
    public var maskStart: Double
    public var maskEnd: Double
}

/// F5-TTS's speech editing: the span's mel frames are zeroed in the condition and regenerated from the text
/// and the real audio on both sides. The span keeps its own frame count, so nothing after it moves.
///
/// This is `CFM.sample` with `edit_mask`, as the bake-off's `runner_f5.py` calls it: classifier-free guidance,
/// sway-sampled times, Euler steps.
public final class Infiller {
    public let model: LoadedModel
    let mel = MelSpectrogram()
    static let targetRMS: Double = 0.1

    public init(model: LoadedModel) { self.model = model }

    /// Regenerates the span. `noise`, `[1, frames + 1, 100]`, replaces the seeded noise, for checking against
    /// another implementation fed the same noise.
    public func run(_ request: InfillRequest, noise: MLXArray? = nil) throws -> InfillResult {
        let rate = Double(MelSpectrogram.sampleRate)
        let hop = Double(MelSpectrogram.hopLength)
        guard !request.audio.isEmpty else { throw CueCanMLError("The audio is empty.") }
        let rms = (request.audio.reduce(0.0) { $0 + Double($1) * Double($1) } / Double(request.audio.count))
            .squareRoot()
        guard rms > 0 else { throw CueCanMLError("The audio is silent.") }
        let gain = rms < Self.targetRMS ? Self.targetRMS / rms : 1
        let audio = gain == 1 ? request.audio : request.audio.map { Float(Double($0) * gain) }

        let frames = try mel(audio)
        let n = frames.count
        let start = Int((request.spanStart * rate / hop).rounded(.toNearestOrEven))
        let end = Int((request.spanEnd * rate / hop).rounded(.toNearestOrEven))
        guard 0 <= start, start < end, end <= n else {
            throw CueCanMLError("The span is outside the audio.")
        }
        let tokens = model.folder.vocabulary.encode(request.text)
        // As CFM.sample: at least one frame more than the audio or the text, so something is generated.
        let length = max(tokens.count, n) + 1
        let channels = MelSpectrogram.melCount

        var condition = [Float](repeating: 0, count: length * channels)
        var keep = [Float](repeating: 0, count: length)
        for i in 0 ..< n where i < start || i >= end {
            keep[i] = 1
            for k in 0 ..< channels { condition[i * channels + k] = frames[i][k] }
        }
        let cond = MLXArray(condition).reshaped([1, length, channels])
        let keepMask = MLXArray(keep).reshaped([1, length, 1])

        let dtype = model.computeType
        let dit = model.dit
        let text = concatenated(
            [
                dit.textEmbed(tokens, length: length, drop: false, dtype: dtype),
                dit.textEmbed(tokens, length: length, drop: true, dtype: dtype),
            ], axis: 0)
        let condBatch = concatenated([cond, MLXArray.zeros(like: cond)], axis: 0).asType(dtype)
        let rope = Rope(length: length, headDim: model.folder.summary.architecture.headDim, dtype: dtype)
        eval(text, condBatch, rope.cos, rope.sin)

        var x: MLXArray
        if let noise {
            guard noise.shape == [1, length, channels] else {
                throw CueCanMLError("The noise is \(noise.shape), not [1, \(length), \(channels)].")
            }
            x = noise.asType(.float32)
        } else {
            x = MLXRandom.normal([1, length, channels], key: MLXRandom.key(request.seed))
        }
        let times = Self.times(steps: request.steps, sway: request.swayCoef)
        for step in 0 ..< request.steps {
            let batch = concatenated([x, x], axis: 0).asType(dtype)
            let flow = dit(batch, cond: condBatch, text: text, time: times[step], rope: rope).asType(.float32)
            let conditioned = flow[0 ..< 1]
            let unconditioned = flow[1 ..< 2]
            let velocity = conditioned + (conditioned - unconditioned) * request.cfgStrength
            x = x + (times[step + 1] - times[step]) * velocity
            eval(x)
        }
        let joined = keepMask * cond + (1 - keepMask) * x
        let wave = model.vocos.decode(joined)
        eval(wave)
        var samples = wave.asArray(Float.self)
        if gain != 1 {
            samples = samples.map { Float(Double($0) / gain) }
        }
        return InfillResult(
            samples: samples, maskStart: Double(start) * hop / rate, maskEnd: Double(end) * hop / rate)
    }

    /// The ODE's times: F5's empirically pruned schedule where it has one for this many steps, evenly spaced
    /// otherwise, then sway sampling, which spends more steps early, where the flow changes most.
    public static func times(steps: Int, sway: Float) -> [Float] {
        let pruned: [Int: [Int]] = [
            5: [0, 2, 4, 8, 16, 32],
            6: [0, 2, 4, 6, 8, 16, 32],
            7: [0, 2, 4, 6, 8, 16, 24, 32],
            10: [0, 2, 4, 6, 8, 12, 16, 20, 24, 28, 32],
            12: [0, 2, 4, 6, 8, 10, 12, 14, 16, 20, 24, 28, 32],
            16: [0, 1, 2, 3, 4, 5, 6, 7, 8, 10, 12, 14, 16, 20, 24, 28, 32],
        ]
        let base = pruned[steps]?.map { Float($0) / 32 } ?? (0 ... steps).map { Float($0) / Float(steps) }
        return base.map { $0 + sway * (Foundation.cos(Float.pi / 2 * $0) - 1 + $0) }
    }
}
