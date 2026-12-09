// Copyright (c) 2026 Jelled Media, LLC.
// Source-available (CueCan Source-Available License, see LICENSE): not open source; no reuse in other products.

// Vocos (`charactr/vocos-mel-24khz`, MIT) on MLX: mel frames to a 24 kHz waveform. The layers follow the
// `vocos` Python package's `VocosBackbone` and `ISTFTHead`, with `torch.istft(center=True)` written out.

import Foundation
import MLX
import MLXFFT
import MLXNN

final class VocosConvNeXtBlock: Module {
    @ModuleInfo var dwconv: Conv1d
    @ModuleInfo var norm: LayerNorm
    @ModuleInfo var pwconv1: Linear
    @ModuleInfo var pwconv2: Linear
    var gamma: MLXArray

    init(dim: Int, intermediateDim: Int) {
        _dwconv.wrappedValue = Conv1d(inputChannels: dim, outputChannels: dim, kernelSize: 7, padding: 3, groups: dim)
        _norm.wrappedValue = LayerNorm(dimensions: dim, eps: 1e-6, affine: true)
        _pwconv1.wrappedValue = Linear(dim, intermediateDim)
        _pwconv2.wrappedValue = Linear(intermediateDim, dim)
        gamma = MLXArray.ones([dim])
    }

    func callAsFunction(_ x: MLXArray) -> MLXArray {
        x + gamma * pwconv2(gelu(pwconv1(norm(dwconv(x)))))
    }
}

final class VocosBackbone: Module {
    @ModuleInfo var embed: Conv1d
    @ModuleInfo var norm: LayerNorm
    @ModuleInfo var convnext: [VocosConvNeXtBlock]
    @ModuleInfo(key: "final_layer_norm") var finalNorm: LayerNorm

    init(_ a: VocosArchitecture) {
        _embed.wrappedValue = Conv1d(inputChannels: a.melChannels, outputChannels: a.dim, kernelSize: 7, padding: 3)
        _norm.wrappedValue = LayerNorm(dimensions: a.dim, eps: 1e-6, affine: true)
        _convnext.wrappedValue = (0 ..< a.layers).map { _ in
            VocosConvNeXtBlock(dim: a.dim, intermediateDim: a.intermediateDim)
        }
        _finalNorm.wrappedValue = LayerNorm(dimensions: a.dim, eps: 1e-6, affine: true)
    }

    func callAsFunction(_ mel: MLXArray) -> MLXArray {
        var x = norm(embed(mel))
        for block in convnext { x = block(x) }
        return finalNorm(x)
    }
}

final class VocosHead: Module {
    @ModuleInfo var out: Linear

    init(_ a: VocosArchitecture) {
        _out.wrappedValue = Linear(a.dim, a.fftSize + 2)
    }
}

/// The vocoder F5-TTS v1 Base was trained against.
public final class Vocos: Module {
    @ModuleInfo var backbone: VocosBackbone
    @ModuleInfo var head: VocosHead
    let architecture: VocosArchitecture

    public init(_ a: VocosArchitecture = VocosArchitecture()) {
        architecture = a
        _backbone.wrappedValue = VocosBackbone(a)
        _head.wrappedValue = VocosHead(a)
    }

    /// The waveform for `mel`, `[1, frames, 100]` log-mel: `hop × (frames − 1)` samples, as `torch.istft` with
    /// `center=True` returns.
    public func decode(_ mel: MLXArray) -> MLXArray {
        let n = architecture.fftSize
        let hop = architecture.hopLength
        let bins = n / 2 + 1
        let x = head.out(backbone(mel.asType(.float32)))[0]  // [frames, n + 2]
        let frames = x.dim(0)
        let magnitude = minimum(exp(x[0..., 0 ..< bins]), MLXArray(Float(100)))
        let phase = x[0..., bins...]
        let spectrum = (magnitude * cos(phase)) + (magnitude * sin(phase)) * MLXArray(real: 0, imaginary: 1)
        let window = MLXArray(MelSpectrogram.periodicHann(n))
        let segments = irfft(spectrum, n: n, axis: -1) * window  // [frames, n]

        let overlap = n / hop
        let summed = Self.overlapAdd(segments, hop: hop, overlap: overlap)
        let envelope = Self.overlapAdd(
            repeated((window * window).expandedDimensions(axis: 0), count: frames, axis: 0), hop: hop, overlap: overlap)
        let start = n / 2
        let length = hop * (frames - 1)
        return summed[start ..< start + length] / envelope[start ..< start + length]
    }

    /// Overlap-adds `[frames, hop × overlap]` segments at `hop`: each segment's `overlap` slices of one hop are
    /// shifted onto the frames after it and summed, which needs no scatter.
    static func overlapAdd(_ segments: MLXArray, hop: Int, overlap: Int) -> MLXArray {
        let frames = segments.dim(0)
        let pieces = segments.reshaped([frames, overlap, hop])
        var total = MLXArray.zeros([frames + overlap - 1, hop], dtype: segments.dtype)
        for j in 0 ..< overlap {
            total = total + padded(pieces[0..., j, 0...], widths: [.init((j, overlap - 1 - j)), .init((0, 0))])
        }
        return total.reshaped([-1])
    }
}
