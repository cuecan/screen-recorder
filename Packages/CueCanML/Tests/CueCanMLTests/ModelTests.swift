// Copyright (c) 2026 Jelled Media, LLC.
// Source-available (CueCan Source-Available License, see LICENSE): not open source; no reuse in other products.

import Foundation
import MLX
import Testing

@testable import CueCanML

/// Checks that load real weights and run on the GPU. Off unless asked for:
///
/// - `CUECAN_ML_WEIGHTS`: a model folder, e.g. one `scripts/models/prepare-openf5-safetensors.py` wrote.
/// - `CUECAN_ML_METALLIB`: MLX's `default.metallib` (or `mlx.metallib`), which SwiftPM's own build doesn't make;
///   `scripts/build-cuecan-ml.sh` writes one.
/// - `CUECAN_ML_PARITY_WORK` (with FP32 weights): the parity check's work folder, with the PyTorch reference's
///   same-noise outputs (`Parity/README.md`).
enum GPUTests {
    static let environment = ProcessInfo.processInfo.environment
    static let weights = environment["CUECAN_ML_WEIGHTS"].map { URL(filePath: $0) }
    static let enabled = weights != nil && environment["CUECAN_ML_METALLIB"] != nil

    /// Loaded once; the suite runs its tests one at a time.
    nonisolated(unsafe) static let model: LoadedModel? = {
        guard enabled, let weights, let metallib = environment["CUECAN_ML_METALLIB"] else { return nil }
        GPU.metallib = URL(filePath: metallib)
        return try? LoadedModel(folder: ModelFolder(url: weights, defaultVocos: nil))
    }()
}

@Suite(.serialized, .enabled(if: GPUTests.enabled)) struct ModelTests {
    @Test func infillKeepsTheWindowsLength() throws {
        let model = try #require(GPUTests.model)
        // A synthetic vowel-like tone: enough to check the plumbing, not how anything sounds.
        let audio = (0 ..< 72_000).map { i -> Float in
            let t = Float(i) / 24_000
            return 0.2 * sin(2 * .pi * 140 * t) + 0.1 * sin(2 * .pi * 280 * t) + 0.05 * sin(2 * .pi * 700 * t)
        }
        let request = InfillRequest(
            audio: audio, text: "a test of the plumbing", spanStart: 1.35, spanEnd: 1.65, seed: 0, steps: 4,
            cfgStrength: 2, swayCoef: -1)
        let result = try Infiller(model: model).run(request)
        let frames = MelSpectrogram.frameCount(sampleCount: audio.count)
        #expect(result.samples.count == 256 * frames)
        let finite = result.samples.allSatisfy { $0.isFinite }
        #expect(finite)
        #expect(abs(result.maskStart - Double(127) * 256 / 24_000) < 1e-9)  // round(1.35 × 93.75) = 127
        #expect(abs(result.maskEnd - Double(155) * 256 / 24_000) < 1e-9)  // round(1.65 × 93.75) = 155
    }

    @Test func sameSeedSameOutput() throws {
        let model = try #require(GPUTests.model)
        let audio = (0 ..< 48_000).map { Float(sin(Double($0) / 30) * 0.2) }
        let request = InfillRequest(
            audio: audio, text: "again", spanStart: 0.85, spanEnd: 1.15, seed: 3, steps: 2, cfgStrength: 2,
            swayCoef: -1)
        let infiller = Infiller(model: model)
        let first = try infiller.run(request).samples
        let second = try infiller.run(request).samples
        #expect(first == second)
    }

    @Test func quantizedLayersRoundTrip() throws {
        let model = try #require(GPUTests.model)
        guard model.folder.summary.quantization == nil else { return }
        let dit = F5DiT(model.folder.summary.architecture)
        LoadedModel.quantizeLayers(of: dit, quantization: Quantization(bits: 8, groupSize: 64))
        let names = Set(dit.parameters().flattened().map { WeightNames.canonical(forModulePath: $0.0) })
        #expect(names.contains("transformer_blocks.0.attn.to_q.scales"))
        #expect(names.contains("transformer_blocks.21.ff.ff.2.biases"))
        #expect(!names.contains("proj_out.scales"))
    }

    /// cuecan-ml against F5-TTS's PyTorch on c01, both fed the same noise. Needs FP32 weights.
    @Test(.enabled(if: GPUTests.environment["CUECAN_ML_PARITY_WORK"] != nil))
    func matchesPyTorchGivenTheSameNoise() throws {
        let model = try #require(GPUTests.model)
        let work = try #require(GPUTests.environment["CUECAN_ML_PARITY_WORK"])
        let jobs = try JSONDecoder().decode(
            SmoothJoinJobs.self, from: Data(contentsOf: URL(filePath: "\(work)/jobs-torch-fp32-samenoise.json")))
        let job = try #require(jobs.jobs.first)
        let result = try Infiller(model: model).run(
            InfillRequest(
                audio: WAVFiles.readMono(URL(filePath: job.wav), sampleRate: 24_000), text: job.text,
                spanStart: job.spanStart, spanEnd: job.spanEnd, seed: 0, steps: 32, cfgStrength: 2, swayCoef: -1),
            noise: loadArray(url: URL(filePath: try #require(job.noise))))
        let reference = try WAVFiles.readMono(URL(filePath: job.out), sampleRate: 24_000)
        #expect(reference.count == result.samples.count)
        let s = Int(result.maskStart * 24_000), e = Int(result.maskEnd * 24_000)
        let signal = reference[s ..< e].reduce(0) { $0 + Double($1) * Double($1) }
        let noise = zip(reference[s ..< e], result.samples[s ..< e]).reduce(0) { $0 + pow(Double($1.0 - $1.1), 2) }
        // Measured 85.5 dB on c01 with FP32 weights in the Round 4 parity check. 60 dB leaves room for MLX and PyTorch
        // updates without letting a real mistake through.
        #expect(10 * log10(signal / noise) > 60)
    }
}
