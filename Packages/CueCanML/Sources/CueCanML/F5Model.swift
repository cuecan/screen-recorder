// Copyright (c) 2026 Jelled Media, LLC.
// Source-available (CueCan Source-Available License, see LICENSE): not open source; no reuse in other products.

// F5-TTS v1 Base's DiT on MLX. The layers follow F5-TTS's PyTorch code (`f5_tts/model/backbones/dit.py` and
// `modules.py`, MIT) as the bake-off ran it; the MLX idioms follow f5-tts-swift (MIT, Lucas Newman).

import Foundation
import MLX
import MLXNN

/// Global response normalisation, over the sequence. Computed in float32 because a sum of squares over a few
/// hundred frames can pass float16's range.
final class GRN: Module {
    var gamma: MLXArray
    var beta: MLXArray

    init(dim: Int) {
        gamma = MLXArray.zeros([1, 1, dim])
        beta = MLXArray.zeros([1, 1, dim])
    }

    func callAsFunction(_ x: MLXArray) -> MLXArray {
        let wide = x.asType(.float32)
        let norm = sqrt((wide * wide).sum(axis: 1, keepDims: true))
        let scaled = norm / (norm.mean(axis: -1, keepDims: true) + 1e-6)
        return (gamma.asType(.float32) * (wide * scaled) + beta.asType(.float32) + wide).asType(x.dtype)
    }
}

/// ConvNeXt V2, the text encoder's block.
final class ConvNeXtV2Block: Module {
    @ModuleInfo var dwconv: Conv1d
    @ModuleInfo var norm: LayerNorm
    @ModuleInfo var pwconv1: Linear
    @ModuleInfo var grn: GRN
    @ModuleInfo var pwconv2: Linear

    init(dim: Int, intermediateDim: Int) {
        _dwconv.wrappedValue = Conv1d(inputChannels: dim, outputChannels: dim, kernelSize: 7, padding: 3, groups: dim)
        _norm.wrappedValue = LayerNorm(dimensions: dim, eps: 1e-6, affine: true)
        _pwconv1.wrappedValue = Linear(dim, intermediateDim)
        _grn.wrappedValue = GRN(dim: intermediateDim)
        _pwconv2.wrappedValue = Linear(intermediateDim, dim)
    }

    func callAsFunction(_ x: MLXArray) -> MLXArray {
        x + pwconv2(grn(gelu(pwconv1(norm(dwconv(x))))))
    }
}

/// Characters to the text condition: an embedding, sinusoidal positions, and the ConvNeXt blocks, with
/// padding held at zero throughout.
final class TextEmbedding: Module {
    @ModuleInfo(key: "text_embed") var embed: Embedding
    @ModuleInfo(key: "text_blocks") var blocks: [ConvNeXtV2Block]
    let dim: Int

    init(rows: Int, dim: Int, blocks: Int) {
        self.dim = dim
        _embed.wrappedValue = Embedding(embeddingCount: rows, dimensions: dim)
        _blocks.wrappedValue = (0 ..< blocks).map { _ in ConvNeXtV2Block(dim: dim, intermediateDim: dim * 2) }
    }

    /// `tokens` from the character table; `length` is the number of mel frames, which the text is padded or
    /// cut to. `drop` is the unconditional pass of classifier-free guidance, which keeps the padding mask.
    func callAsFunction(_ tokens: [Int32], length: Int, drop: Bool, dtype: DType) -> MLXArray {
        var ids = tokens.prefix(length).map { $0 + 1 }
        ids += [Int32](repeating: 0, count: length - ids.count)
        let keep = MLXArray(ids.map { $0 == 0 ? Float(0) : 1 }).reshaped([1, length, 1]).asType(dtype)
        if drop { ids = [Int32](repeating: 0, count: length) }
        var x = embed(MLXArray(ids).reshaped([1, length])).asType(dtype)
        x = (x + Self.positions(length: length, dim: dim).asType(dtype)) * keep
        for block in blocks {
            x = block(x) * keep
        }
        return x
    }

    /// F5's `precompute_freqs_cis`: cosines then sines of position × 10000^(−2i/dim).
    static func positions(length: Int, dim: Int) -> MLXArray {
        let half = dim / 2
        let frequencies = MLXArray((0 ..< half).map { 1 / Foundation.pow(10_000, Float(2 * $0) / Float(dim)) })
        let t = MLXArray((0 ..< length).map(Float.init))
        let angles = outer(t, frequencies)
        return concatenated([cos(angles), sin(angles)], axis: -1).expandedDimensions(axis: 0)
    }
}

/// Two grouped convolutions with Mish, added back to the input as a position signal.
final class ConvPositionEmbedding: Module {
    @ModuleInfo var conv1: Conv1d
    @ModuleInfo var conv2: Conv1d

    init(dim: Int) {
        _conv1.wrappedValue = Conv1d(inputChannels: dim, outputChannels: dim, kernelSize: 31, padding: 15, groups: 16)
        _conv2.wrappedValue = Conv1d(inputChannels: dim, outputChannels: dim, kernelSize: 31, padding: 15, groups: 16)
    }

    func callAsFunction(_ x: MLXArray) -> MLXArray { mish(conv2(mish(conv1(x)))) }
}

/// The noisy mel, the masked condition and the text, joined and projected to the model's width.
final class InputEmbedding: Module {
    @ModuleInfo var proj: Linear
    @ModuleInfo(key: "conv_pos_embed") var position: ConvPositionEmbedding

    init(melChannels: Int, textDim: Int, dim: Int) {
        _proj.wrappedValue = Linear(melChannels * 2 + textDim, dim)
        _position.wrappedValue = ConvPositionEmbedding(dim: dim)
    }

    func callAsFunction(_ x: MLXArray, cond: MLXArray, text: MLXArray) -> MLXArray {
        let h = proj(concatenated([x, cond, text], axis: -1))
        return position(h) + h
    }
}

/// The flow time to a conditioning vector: a 256-wide sinusoid, then an MLP.
final class TimestepEmbedding: Module {
    @ModuleInfo var linear1: Linear
    @ModuleInfo var linear2: Linear

    init(dim: Int) {
        _linear1.wrappedValue = Linear(256, dim)
        _linear2.wrappedValue = Linear(dim, dim)
    }

    func callAsFunction(_ time: Float, dtype: DType) -> MLXArray {
        let half = 128
        let step = Foundation.log(Float(10_000)) / Float(half - 1)
        let frequencies = MLXArray((0 ..< half).map { Foundation.exp(Float($0) * -step) })
        let angles = 1000 * time * frequencies
        let hidden = concatenated([sin(angles), cos(angles)], axis: -1).reshaped([1, 2 * half]).asType(dtype)
        return linear2(silu(linear1(hidden)))
    }
}

/// Self-attention with rotary positions on every head and no mask (a single window needs none).
final class Attention: Module {
    @ModuleInfo(key: "to_q") var toQ: Linear
    @ModuleInfo(key: "to_k") var toK: Linear
    @ModuleInfo(key: "to_v") var toV: Linear
    @ModuleInfo(key: "to_out") var toOut: Linear
    let heads: Int

    init(dim: Int, heads: Int) {
        self.heads = heads
        _toQ.wrappedValue = Linear(dim, dim)
        _toK.wrappedValue = Linear(dim, dim)
        _toV.wrappedValue = Linear(dim, dim)
        _toOut.wrappedValue = Linear(dim, dim)
    }

    func callAsFunction(_ x: MLXArray, rope: Rope) -> MLXArray {
        let (batch, length) = (x.dim(0), x.dim(1))
        func split(_ y: MLXArray) -> MLXArray { y.reshaped([batch, length, heads, -1]).transposed(0, 2, 1, 3) }
        let q = rope.apply(split(toQ(x)))
        let k = rope.apply(split(toK(x)))
        let v = split(toV(x))
        let headDim = q.dim(-1)
        let out = scaledDotProductAttention(
            queries: q, keys: k, values: v, scale: 1 / Float(headDim).squareRoot(), mask: nil)
        return toOut(out.transposed(0, 2, 1, 3).reshaped([batch, length, -1]))
    }
}

/// x-transformers' rotary embedding as F5 calls it: frequencies repeated in pairs, and each consecutive
/// pair of channels rotated together.
struct Rope {
    let cos: MLXArray
    let sin: MLXArray

    init(length: Int, headDim: Int, dtype: DType) {
        let inverse = (0 ..< headDim / 2).map { 1 / Foundation.pow(Float(10_000), Float(2 * $0) / Float(headDim)) }
        let paired = MLXArray(inverse.flatMap { [$0, $0] })
        let angles = outer(MLXArray((0 ..< length).map(Float.init)), paired).reshaped([1, 1, length, headDim])
        cos = MLX.cos(angles).asType(dtype)
        sin = MLX.sin(angles).asType(dtype)
    }

    func apply(_ x: MLXArray) -> MLXArray {
        let shape = x.shape
        let pairs = x.reshaped(Array(shape.dropLast()) + [shape[shape.count - 1] / 2, 2])
        let first = pairs[.ellipsis, 0]
        let second = pairs[.ellipsis, 1]
        let rotated = stacked([-second, first], axis: -1).reshaped(shape)
        return x * cos + rotated * sin
    }
}

/// Adaptive layer norm: the time vector gives a shift, a scale and a gate for attention and for the MLP.
final class AdaLayerNorm: Module {
    @ModuleInfo var linear: Linear
    let norm: LayerNorm

    init(dim: Int) {
        _linear.wrappedValue = Linear(dim, dim * 6)
        norm = LayerNorm(dimensions: dim, eps: 1e-6, affine: false)
    }

    func callAsFunction(_ x: MLXArray, time: MLXArray) -> (MLXArray, [MLXArray]) {
        let parts = linear(silu(time)).split(parts: 6, axis: 1).map { $0.expandedDimensions(axis: 1) }
        return (norm(x) * (1 + parts[1]) + parts[0], parts)
    }
}

/// The final adaptive layer norm: scale then shift, in that order.
final class AdaLayerNormFinal: Module {
    @ModuleInfo var linear: Linear
    let norm: LayerNorm

    init(dim: Int) {
        _linear.wrappedValue = Linear(dim, dim * 2)
        norm = LayerNorm(dimensions: dim, eps: 1e-6, affine: false)
    }

    func callAsFunction(_ x: MLXArray, time: MLXArray) -> MLXArray {
        let parts = linear(silu(time)).split(parts: 2, axis: 1).map { $0.expandedDimensions(axis: 1) }
        return norm(x) * (1 + parts[0]) + parts[1]
    }
}

final class FeedForward: Module {
    @ModuleInfo(key: "project_in") var projectIn: Linear
    @ModuleInfo(key: "project_out") var projectOut: Linear

    init(dim: Int, multiplier: Int) {
        _projectIn.wrappedValue = Linear(dim, dim * multiplier)
        _projectOut.wrappedValue = Linear(dim * multiplier, dim)
    }

    func callAsFunction(_ x: MLXArray) -> MLXArray { projectOut(geluApproximate(projectIn(x))) }
}

final class DiTBlock: Module {
    @ModuleInfo(key: "attn_norm") var attentionNorm: AdaLayerNorm
    @ModuleInfo(key: "attn") var attention: Attention
    @ModuleInfo var ff: FeedForward
    let ffNorm: LayerNorm

    init(dim: Int, heads: Int, ffMultiplier: Int) {
        _attentionNorm.wrappedValue = AdaLayerNorm(dim: dim)
        _attention.wrappedValue = Attention(dim: dim, heads: heads)
        _ff.wrappedValue = FeedForward(dim: dim, multiplier: ffMultiplier)
        ffNorm = LayerNorm(dimensions: dim, eps: 1e-6, affine: false)
    }

    func callAsFunction(_ x: MLXArray, time: MLXArray, rope: Rope) -> MLXArray {
        let (normed, p) = attentionNorm(x, time: time)
        var x = x + p[2] * attention(normed, rope: rope)
        let ffInput = ffNorm(x) * (1 + p[4]) + p[3]
        x = x + p[5] * ff(ffInput)
        return x
    }
}

/// F5-TTS's DiT: predicts the flow from noisy mel toward speech, given the masked mel and the text.
public final class F5DiT: Module {
    @ModuleInfo(key: "time_embed") var timeEmbed: TimestepEmbedding
    @ModuleInfo(key: "text_embed") var textEmbed: TextEmbedding
    @ModuleInfo(key: "input_embed") var inputEmbed: InputEmbedding
    @ModuleInfo(key: "transformer_blocks") var blocks: [DiTBlock]
    @ModuleInfo(key: "norm_out") var normOut: AdaLayerNormFinal
    @ModuleInfo(key: "proj_out") var projOut: Linear
    public let architecture: F5Architecture

    public init(_ a: F5Architecture) {
        architecture = a
        _timeEmbed.wrappedValue = TimestepEmbedding(dim: a.dim)
        _textEmbed.wrappedValue = TextEmbedding(rows: a.textEmbeddingRows, dim: a.textDim, blocks: a.textBlocks)
        _inputEmbed.wrappedValue = InputEmbedding(melChannels: a.melChannels, textDim: a.textDim, dim: a.dim)
        _blocks.wrappedValue = (0 ..< a.depth).map { _ in
            DiTBlock(dim: a.dim, heads: a.heads, ffMultiplier: a.ffMultiplier)
        }
        _normOut.wrappedValue = AdaLayerNormFinal(dim: a.dim)
        _projOut.wrappedValue = Linear(a.dim, a.melChannels)
    }

    /// The flow for a batch: `x`, `cond` and `text` are `[batch, frames, …]` in the model's type; `time` is
    /// one time for the whole batch.
    func callAsFunction(_ x: MLXArray, cond: MLXArray, text: MLXArray, time: Float, rope: Rope) -> MLXArray {
        let dtype = x.dtype
        let t = repeated(timeEmbed(time, dtype: dtype), count: x.dim(0), axis: 0)
        var h = inputEmbed(x, cond: cond, text: text)
        for block in blocks {
            h = block(h, time: t, rope: rope)
        }
        return projOut(normOut(h, time: t))
    }
}
