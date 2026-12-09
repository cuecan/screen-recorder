// Copyright (c) 2026 Jelled Media, LLC.
// Source-available (CueCan Source-Available License, see LICENSE): not open source; no reuse in other products.

import Accelerate
import Foundation

/// The log-mel front end F5-TTS and Vocos were trained on: torchaudio's `MelSpectrogram` with a centred,
/// reflect-padded STFT, magnitude (not power), an HTK mel scale with no normalisation, then `log(max(x, 1e-5))`.
///
/// Runs on the CPU with Accelerate, so it can be checked against Python without a GPU.
public struct MelSpectrogram: Sendable {
    public static let sampleRate = 24_000
    public static let fftSize = 1024
    public static let hopLength = 256
    public static let melCount = 100

    /// The mel filters, `[bin][mel]`, 513 × 100.
    public let filters: [[Float]]
    private let window: [Float]

    public init() {
        filters = Self.melFilters(bins: Self.fftSize / 2 + 1, mels: Self.melCount, sampleRate: Self.sampleRate)
        window = Self.periodicHann(Self.fftSize)
    }

    /// The number of frames for `sampleCount` samples: one per hop, plus one, as a centred STFT gives.
    public static func frameCount(sampleCount: Int) -> Int { 1 + sampleCount / hopLength }

    /// The log-mel frames of `audio`, `[frame][mel]`.
    public func callAsFunction(_ audio: [Float]) throws -> [[Float]] {
        let n = Self.fftSize
        let pad = n / 2
        guard audio.count > pad else {
            throw CueCanMLError("The audio is too short to read.")
        }
        // Reflect padding, as torch.stft's `center=True, pad_mode="reflect"`: the edge sample isn't repeated.
        var padded = [Float](repeating: 0, count: audio.count + 2 * pad)
        for i in 0 ..< pad {
            padded[i] = audio[pad - i]
            padded[pad + audio.count + i] = audio[audio.count - 2 - i]
        }
        padded.replaceSubrange(pad ..< pad + audio.count, with: audio)

        let dft: vDSP.DiscreteFourierTransform<Float>
        do {
            dft = try vDSP.DiscreteFourierTransform(
                previousDFT: nil, count: n, direction: .forward, transformType: .complexComplex, ofType: Float.self)
        } catch {
            throw CueCanMLError("The audio can't be analysed on this Mac.")
        }

        let frames = Self.frameCount(sampleCount: audio.count)
        let bins = n / 2 + 1
        var real = [Float](repeating: 0, count: n)
        let zeros = [Float](repeating: 0, count: n)
        var outReal = [Float](repeating: 0, count: n)
        var outImag = [Float](repeating: 0, count: n)
        var magnitude = [Float](repeating: 0, count: bins)
        var result: [[Float]] = []
        result.reserveCapacity(frames)
        for frame in 0 ..< frames {
            let start = frame * Self.hopLength
            padded.withUnsafeBufferPointer { source in
                vDSP.multiply(
                    UnsafeBufferPointer(rebasing: source[start ..< start + n]), window, result: &real)
            }
            dft.transform(inputReal: real, inputImaginary: zeros, outputReal: &outReal, outputImaginary: &outImag)
            for bin in 0 ..< bins {
                magnitude[bin] = (outReal[bin] * outReal[bin] + outImag[bin] * outImag[bin]).squareRoot()
            }
            var mel = [Float](repeating: 0, count: Self.melCount)
            for bin in 0 ..< bins where magnitude[bin] != 0 {
                let m = magnitude[bin]
                let row = filters[bin]
                for k in 0 ..< Self.melCount where row[k] != 0 {
                    mel[k] += m * row[k]
                }
            }
            result.append(mel.map { Foundation.log(max($0, 1e-5)) })
        }
        return result
    }

    /// torchaudio's `melscale_fbanks` with `mel_scale="htk"`, `norm=None`, from 0 Hz to Nyquist.
    public static func melFilters(bins: Int, mels: Int, sampleRate: Int) -> [[Float]] {
        func hzToMel(_ f: Double) -> Double { 2595 * log10(1 + f / 700) }
        func melToHz(_ m: Double) -> Double { 700 * (pow(10, m / 2595) - 1) }
        let nyquist = Double(sampleRate) / 2
        let frequencies = (0 ..< bins).map { nyquist * Double($0) / Double(bins - 1) }
        let low = hzToMel(0), high = hzToMel(nyquist)
        let points = (0 ..< mels + 2).map { melToHz(low + (high - low) * Double($0) / Double(mels + 1)) }
        var filters = [[Float]](repeating: [Float](repeating: 0, count: mels), count: bins)
        for bin in 0 ..< bins {
            for m in 0 ..< mels {
                let down = (frequencies[bin] - points[m]) / (points[m + 1] - points[m])
                let up = (points[m + 2] - frequencies[bin]) / (points[m + 2] - points[m + 1])
                filters[bin][m] = Float(max(0, min(down, up)))
            }
        }
        return filters
    }

    /// `torch.hann_window(n)`: periodic, so it overlap-adds to a constant at a quarter-window hop.
    public static func periodicHann(_ n: Int) -> [Float] {
        (0 ..< n).map { Float(0.5 - 0.5 * cos(2 * Double.pi * Double($0) / Double(n))) }
    }
}
