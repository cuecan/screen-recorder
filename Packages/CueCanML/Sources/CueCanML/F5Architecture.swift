// Copyright (c) 2026 Jelled Media, LLC.
// Source-available (CueCan Source-Available License, see LICENSE): not open source; no reuse in other products.

import Foundation

/// The shape of F5-TTS v1 Base, the only architecture Smooth cut runs (its `F5TTS_v1_Base.yaml`): a 22-layer
/// DiT of width 1024 with 16 heads, a 512-wide text encoder of 4 ConvNeXt V2 blocks, and 100 mel channels.
/// Only the character table's size may differ between checkpoints.
public struct F5Architecture: Sendable, Equatable {
    public var dim = 1024
    public var depth = 22
    public var heads = 16
    public var ffMultiplier = 2
    public var textDim = 512
    public var textBlocks = 4
    public var melChannels = 100
    /// Rows in the text embedding: the character table's size plus one for padding.
    public var textEmbeddingRows: Int

    public init(textEmbeddingRows: Int) { self.textEmbeddingRows = textEmbeddingRows }

    public var headDim: Int { dim / heads }

    /// Every weight's canonical name and its shape in MLX's layout.
    public var expectedShapes: [String: [Int]] {
        var shapes: [String: [Int]] = [:]
        func linear(_ name: String, _ input: Int, _ output: Int) {
            shapes["\(name).weight"] = [output, input]
            shapes["\(name).bias"] = [output]
        }
        linear("time_embed.time_mlp.0", 256, dim)
        linear("time_embed.time_mlp.2", dim, dim)
        shapes["text_embed.text_embed.weight"] = [textEmbeddingRows, textDim]
        for i in 0 ..< textBlocks {
            let p = "text_embed.text_blocks.\(i)"
            shapes["\(p).dwconv.weight"] = [textDim, 7, 1]
            shapes["\(p).dwconv.bias"] = [textDim]
            shapes["\(p).norm.weight"] = [textDim]
            shapes["\(p).norm.bias"] = [textDim]
            linear("\(p).pwconv1", textDim, textDim * 2)
            shapes["\(p).grn.gamma"] = [1, 1, textDim * 2]
            shapes["\(p).grn.beta"] = [1, 1, textDim * 2]
            linear("\(p).pwconv2", textDim * 2, textDim)
        }
        linear("input_embed.proj", melChannels * 2 + textDim, dim)
        for i in [0, 2] {
            shapes["input_embed.conv_pos_embed.conv1d.\(i).weight"] = [dim, 31, dim / 16]
            shapes["input_embed.conv_pos_embed.conv1d.\(i).bias"] = [dim]
        }
        for i in 0 ..< depth {
            let p = "transformer_blocks.\(i)"
            linear("\(p).attn_norm.linear", dim, dim * 6)
            for name in ["to_q", "to_k", "to_v"] { linear("\(p).attn.\(name)", dim, dim) }
            linear("\(p).attn.to_out.0", dim, dim)
            linear("\(p).ff.ff.0.0", dim, dim * ffMultiplier)
            linear("\(p).ff.ff.2", dim * ffMultiplier, dim)
        }
        linear("norm_out.linear", dim, dim * 2)
        linear("proj_out", dim, melChannels)
        return shapes
    }

    /// Whether `cuecan-ml quantize` quantizes this linear layer: only the transformer blocks, which hold
    /// nearly all the weights. The text encoder, embeddings and convolutions stay as they are.
    public static func isQuantizable(_ canonicalLayer: String) -> Bool {
        canonicalLayer.hasPrefix("transformer_blocks.")
    }
}

/// Vocos `charactr/vocos-mel-24khz`'s shape: 100 mel channels in, a 512-wide backbone of 8 ConvNeXt blocks,
/// and an inverse-STFT head for a 1024-point FFT at a 256-sample hop.
public struct VocosArchitecture: Sendable, Equatable {
    public var melChannels = 100
    public var dim = 512
    public var intermediateDim = 1536
    public var layers = 8
    public var fftSize = 1024
    public var hopLength = 256

    public init() {}

    public var expectedShapes: [String: [Int]] {
        var shapes: [String: [Int]] = [
            "backbone.embed.weight": [dim, 7, melChannels], "backbone.embed.bias": [dim],
            "backbone.norm.weight": [dim], "backbone.norm.bias": [dim],
            "backbone.final_layer_norm.weight": [dim], "backbone.final_layer_norm.bias": [dim],
            "head.out.weight": [fftSize + 2, dim], "head.out.bias": [fftSize + 2],
        ]
        for i in 0 ..< layers {
            let p = "backbone.convnext.\(i)"
            shapes["\(p).dwconv.weight"] = [dim, 7, 1]
            shapes["\(p).dwconv.bias"] = [dim]
            shapes["\(p).norm.weight"] = [dim]
            shapes["\(p).norm.bias"] = [dim]
            shapes["\(p).pwconv1.weight"] = [intermediateDim, dim]
            shapes["\(p).pwconv1.bias"] = [intermediateDim]
            shapes["\(p).pwconv2.weight"] = [dim, intermediateDim]
            shapes["\(p).pwconv2.bias"] = [dim]
            shapes["\(p).gamma"] = [dim]
        }
        return shapes
    }
}
