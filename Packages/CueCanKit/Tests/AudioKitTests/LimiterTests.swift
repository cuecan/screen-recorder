// Copyright (c) 2026 Jelled Media, LLC.
// Source-available (CueCan Source-Available License, see LICENSE): not open source; no reuse in other products.

import Foundation
import Testing
@testable import AudioKit

@Suite struct TruePeakLimiterTests {
    /// A voice-like test signal: a steady tone with short, loud transients, peaking well over full scale.
    func spiky(peak: Double = 6) -> AudioSamples {
        var samples = Signal.sine(frequency: 220, peakDecibels: peak - 14, duration: 4)
        let spike = Float(pow(10, peak / 20)) - 0.2
        for start in stride(from: 9_000, to: samples.count - 200, by: 13_000) {
            for offset in 0..<96 { samples[start + offset] += spike * Float(sin(Double(offset) / 96 * .pi)) }
        }
        return AudioSamples(samples: samples, sampleRate: 48_000)
    }

    @Test func truePeaksStayUnderTheCeiling() {
        let input = spiky()
        #expect(TruePeakMeter.truePeak(of: input) > 4)
        let output = TruePeakLimiter(ceiling: -1).process(input)
        #expect(output.truePeak <= -0.99)
        #expect(abs(TruePeakMeter.truePeak(of: output.audio) - output.truePeak) < 1e-9)
        #expect(output.maximumReduction > 5)
    }

    @Test func peaksBetweenSamplesAreCaughtToo() {
        // Every sample sits at ±0.85, under the ceiling, but the waveform between them reaches 1.2.
        let samples = (0..<48_000).map { index -> Float in
            let envelope = min(1, Double(min(index, 47_999 - index)) / 480)
            return Float(1.2 * envelope * sin(Double.pi / 2 * Double(index) + Double.pi / 4))
        }
        let audio = AudioSamples(samples: samples, sampleRate: 48_000)
        #expect(audio.peak < 0.89)
        #expect(TruePeakLimiter(ceiling: -1).process(audio).truePeak <= -0.99)
    }

    @Test func audioUnderTheCeilingIsUntouched() {
        let input = AudioSamples(samples: Signal.sine(frequency: 440, peakDecibels: -6, duration: 1), sampleRate: 48_000)
        let output = TruePeakLimiter(ceiling: -1).process(input)
        #expect(output.audio == input)
        #expect(output.maximumReduction == 0)
    }

    @Test func theGainEasesDownAcrossTheLookAhead() {
        // A steady level with one loud bump, so the gain can be read off the output around it.
        let level: Float = 0.5
        var samples = [Float](repeating: level, count: 9_600)
        for offset in 0..<48 { samples[4_800 + offset] += 1.5 * Float(sin(Double(offset) / 48 * .pi)) }
        let limiter = TruePeakLimiter(ceiling: -1)
        let output = limiter.process(AudioSamples(samples: samples, sampleRate: 48_000))
        let gain = (0..<4_800).map { output.audio.samples[$0] / level }
        let lowest = try! #require(gain.min())
        #expect(lowest < 0.6, "The bump is turned well down before it arrives")
        // Spread over the look-ahead, no one sample takes more than its share of the drop. A drop taken
        // all at once is a click.
        let window = Float((limiter.lookahead * 48_000).rounded())
        let steepest = zip(gain, gain.dropFirst()).map { $0 - $1 }.max() ?? 0
        #expect(steepest <= (1 - lowest) / window * 1.5)
    }

    @Test func aPeakAtTheVeryStartIsHeldToo() {
        let samples = [Float](repeating: 1.6, count: 64) + [Float](repeating: 0.2, count: 4_800)
        let output = TruePeakLimiter(ceiling: -1).process(AudioSamples(samples: samples, sampleRate: 48_000))
        #expect(output.truePeak <= -0.99)
    }

    @Test func theGainIsDownBeforeThePeakArrives() {
        // A loud burst after silence: thanks to the look-ahead, its very first cycle is already under.
        let burst = AudioSamples(samples: Signal.silence(duration: 0.5) + Signal.sine(frequency: 1_000, peakDecibels: 6, duration: 0.5), sampleRate: 48_000)
        let output = TruePeakLimiter(ceiling: -1).process(burst)
        let onset = AudioSamples(samples: Array(output.audio.samples[24_000..<24_048]), sampleRate: 48_000)
        #expect(20 * log10(Double(onset.peak)) <= -0.99)
    }
}

@Suite struct LoudnessStageTests {
    @Test func landsOnTheTargetUnderTheCeiling() {
        // Quiet, with high peaks for its loudness, like a raw voice recording.
        var samples = Signal.sine(frequency: 220, peakDecibels: -30, duration: 6)
        for start in stride(from: 7_000, to: samples.count - 200, by: 11_000) {
            for offset in 0..<120 { samples[start + offset] += 0.2 * Float(sin(Double(offset) / 120 * .pi)) }
        }
        let output = LoudnessStage.process(AudioSamples(samples: samples, sampleRate: 48_000), target: -14, ceiling: -1)
        #expect(abs(output.loudness - -14) <= 0.1)
        #expect(output.truePeak <= -0.99)
        #expect(output.limiterReduction > 3, "Getting there needs the limiter.")
        #expect(output.gain > 14)
    }

    /// Peaks far above the loudness, so reaching the target takes heavy limiting, where loudness no longer
    /// rises dB for dB with gain.
    @Test func landsOnTheTargetUnderHeavyLimiting() {
        var samples = Signal.sine(frequency: 220, peakDecibels: -40, duration: 6)
        for start in stride(from: 2_000, to: samples.count - 300, by: 2_500) {
            for offset in 0..<240 { samples[start + offset] += 0.3 * Float(sin(Double(offset) / 240 * .pi)) }
        }
        let output = LoudnessStage.process(AudioSamples(samples: samples, sampleRate: 48_000), target: -14, ceiling: -1)
        #expect(output.limiterReduction > 8)
        #expect(abs(output.loudness - -14) <= 0.1)
        #expect(output.truePeak <= -0.99)
    }

    @Test func silenceIsLeftAlone() {
        let silence = AudioSamples(samples: Signal.silence(duration: 1), sampleRate: 48_000)
        let output = LoudnessStage.process(silence)
        #expect(output.audio == silence)
        #expect(output.gain == 0)
    }
}
