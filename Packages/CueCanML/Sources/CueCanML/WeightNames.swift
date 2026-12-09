// Copyright (c) 2026 Jelled Media, LLC.
// Source-available (CueCan Source-Available License, see LICENSE): not open source; no reuse in other products.

import Foundation

/// How a checkpoint stores its convolution weights.
public enum WeightLayout: String, Sendable, Codable {
    /// `[out, kernel, in]`, as MLX convolves. What `cuecan-ml quantize` writes.
    case mlx
    /// `[out, in, kernel]`, as a PyTorch `state_dict` saves them.
    case pytorch
}

/// Turns the names a checkpoint uses into the canonical names `cuecan-ml` uses, and back.
///
/// The canonical names are F5-TTS's own PyTorch names under its `transformer`, so a raw `F5TTS_v1_Base`
/// checkpoint, a training checkpoint's EMA weights and an MLX conversion all arrive at the same table.
public enum WeightNames {
    /// Prefixes a checkpoint may carry around the transformer's own names, longest first.
    static let prefixes = ["ema_model.transformer.", "ema_model.", "transformer.", "model."]

    /// Entries in a checkpoint that aren't weights, or that `cuecan-ml` computes itself.
    static func isIgnored(_ name: String) -> Bool {
        name == "initted" || name == "step" || name.hasPrefix("mel_spec.") || name.hasSuffix("rotary_embed.inv_freq")
    }

    /// The canonical name for a checkpoint's tensor, or nil if it isn't a weight.
    ///
    /// MLX conversions wrap sequential containers in a `layers` level (`ff.ff.layers.0.layers.0`); that level
    /// is dropped, so they match PyTorch's `ff.ff.0.0`.
    public static func canonical(_ name: String) -> String? {
        var name = name
        if let prefix = prefixes.first(where: { name.hasPrefix($0) }) {
            name.removeFirst(prefix.count)
            if prefix == "ema_model.", name.hasPrefix("transformer.") { name.removeFirst("transformer.".count) }
        }
        guard !isIgnored(name), !name.isEmpty else { return nil }
        return name.split(separator: ".", omittingEmptySubsequences: false).filter { $0 != "layers" }
            .joined(separator: ".")
    }

    /// Canonical name fragments and the module paths the Swift model uses for them. The Swift model can't
    /// number a layer `2` when the PyTorch container's `1` was an activation, so those get names of their own.
    static let modulePaths: [(canonical: String, module: String)] = [
        ("conv_pos_embed.conv1d.0.", "conv_pos_embed.conv1."),
        ("conv_pos_embed.conv1d.2.", "conv_pos_embed.conv2."),
        ("time_embed.time_mlp.0.", "time_embed.linear1."),
        ("time_embed.time_mlp.2.", "time_embed.linear2."),
        (".ff.ff.0.0.", ".ff.project_in."),
        (".ff.ff.2.", ".ff.project_out."),
        (".attn.to_out.0.", ".attn.to_out."),
    ]

    /// The Swift model's parameter path for a canonical name.
    public static func modulePath(forCanonical name: String) -> String {
        var path = name
        for (canonical, module) in modulePaths where path.contains(canonical) {
            path = path.replacingOccurrences(of: canonical, with: module)
        }
        return path
    }

    /// The canonical name for a Swift model parameter path.
    public static func canonical(forModulePath path: String) -> String {
        var name = path
        for (canonical, module) in modulePaths where name.contains(module) {
            name = name.replacingOccurrences(of: module, with: canonical)
        }
        return name
    }

    /// The kernel size of a convolution weight, by canonical name, or nil if the tensor isn't one.
    public static func convolutionKernel(_ name: String) -> Int? {
        if name.hasPrefix("input_embed.conv_pos_embed.conv1d."), name.hasSuffix(".weight") { return 31 }
        if name.hasPrefix("text_embed.text_blocks."), name.hasSuffix(".dwconv.weight") { return 7 }
        return nil
    }

    /// Whether a convolution weight of this shape is stored the PyTorch way, `[out, in, kernel]`.
    public static func isPyTorchConvolution(shape: [Int], kernel: Int) -> Bool {
        shape.count == 3 && shape[2] == kernel && shape[1] != kernel
    }
}

/// Vocos's names: its PyTorch `state_dict` names, minus the feature extractor and the window buffers.
public enum VocosNames {
    public static func canonical(_ name: String) -> String? {
        if name.hasPrefix("feature_extractor.") || name.hasSuffix(".window") { return nil }
        return name
    }

    public static func convolutionKernel(_ name: String) -> Int? {
        if name == "backbone.embed.weight" { return 7 }
        if name.hasPrefix("backbone.convnext."), name.hasSuffix(".dwconv.weight") { return 7 }
        return nil
    }
}
