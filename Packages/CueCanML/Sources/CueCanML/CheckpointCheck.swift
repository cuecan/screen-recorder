// Copyright (c) 2026 Jelled Media, LLC.
// Source-available (CueCan Source-Available License, see LICENSE): not open source; no reuse in other products.

import Foundation

/// How a checkpoint's linear layers are quantized.
public struct Quantization: Sendable, Equatable, Codable {
    public var bits: Int
    public var groupSize: Int

    public init(bits: Int, groupSize: Int) {
        self.bits = bits
        self.groupSize = groupSize
    }

    /// The text that goes into the weights version.
    public var mode: String { "affine-\(bits)-\(groupSize)" }
}

/// What checking an F5 checkpoint's header found.
public struct CheckpointSummary: Sendable, Equatable {
    public var layout: WeightLayout
    /// `float16`, `float32` or `bfloat16`: the type of the weights that aren't quantized.
    public var dtype: String
    public var quantization: Quantization?
    public var architecture: F5Architecture
    /// Header name to canonical name, for every tensor that is a weight.
    public var canonicalNames: [String: String]
}

/// Checks that a checkpoint is F5-TTS v1 Base from its header alone, without loading a weight.
public enum CheckpointCheck {
    static func notF5(_ detail: String) -> CueCanMLError {
        CueCanMLError("These weights aren't F5-TTS v1 Base: \(detail).")
    }

    static func dtypeName(_ safetensorsType: String) -> String? {
        ["F16": "float16", "F32": "float32", "BF16": "bfloat16"][safetensorsType]
    }

    /// Checks an F5 checkpoint's tensors against the architecture.
    public static func f5(_ header: SafetensorsHeader) throws -> CheckpointSummary {
        var tensors: [String: SafetensorsHeader.Entry] = [:]
        var names: [String: String] = [:]
        for (name, entry) in header.entries {
            guard let canonical = WeightNames.canonical(name) else { continue }
            guard tensors[canonical] == nil else { throw notF5("it has \(canonical) twice") }
            tensors[canonical] = entry
            names[name] = canonical
        }
        guard let embedding = tensors["text_embed.text_embed.weight"], embedding.shape.count == 2 else {
            throw notF5("it has no text embedding")
        }
        let architecture = F5Architecture(textEmbeddingRows: embedding.shape[0])

        var quantization: Quantization?
        if tensors.keys.contains(where: { $0.hasSuffix(".scales") }) {
            guard let weight = tensors["transformer_blocks.0.attn.to_q.weight"],
                let scales = tensors["transformer_blocks.0.attn.to_q.scales"],
                weight.shape.count == 2, scales.shape.count == 2, scales.shape[1] > 0
            else { throw notF5("its quantized layers are incomplete") }
            let input = architecture.dim
            let bits = weight.shape[1] * 32 / input
            let groupSize = input / scales.shape[1]
            guard [2, 3, 4, 5, 6, 8].contains(bits), [32, 64, 128].contains(groupSize),
                weight.shape[1] * 32 == bits * input, scales.shape[1] * groupSize == input
            else { throw notF5("its quantized layers have an unknown format") }
            quantization = Quantization(bits: bits, groupSize: groupSize)
        }

        var expected = architecture.expectedShapes
        var layouts = Set<WeightLayout>()
        for (name, shape) in architecture.expectedShapes.sorted(by: { $0.key < $1.key }) {
            let layer = String(name.dropLast(name.hasSuffix(".weight") ? ".weight".count : 0))
            if let quantization, name.hasSuffix(".weight"), shape.count == 2,
                F5Architecture.isQuantizable(layer)
            {
                let (output, input) = (shape[0], shape[1])
                let groups = input / quantization.groupSize
                guard tensors[name]?.shape == [output, input * quantization.bits / 32],
                    tensors["\(layer).scales"]?.shape == [output, groups],
                    tensors["\(layer).biases"]?.shape == [output, groups]
                else { throw notF5("\(layer) isn't quantized the same way as the other layers") }
                expected["\(layer).scales"] = [output, groups]
                expected["\(layer).biases"] = [output, groups]
                continue
            }
            guard let entry = tensors[name] else { throw notF5("it has no \(name)") }
            if let kernel = WeightNames.convolutionKernel(name) {
                if WeightNames.isPyTorchConvolution(shape: entry.shape, kernel: kernel) {
                    guard [entry.shape[0], entry.shape[2], entry.shape[1]] == shape else {
                        throw notF5("\(name) is the wrong shape")
                    }
                    layouts.insert(.pytorch)
                } else {
                    guard entry.shape == shape else { throw notF5("\(name) is the wrong shape") }
                    layouts.insert(.mlx)
                }
            } else if entry.shape != shape {
                throw notF5("\(name) is the wrong shape")
            }
        }
        if let extra = tensors.keys.sorted().first(where: { expected[$0] == nil }) {
            throw notF5("it has a weight Smooth cut doesn't know, \(extra)")
        }
        guard layouts.count == 1, let layout = layouts.first else {
            throw notF5("its convolution weights are stored two different ways")
        }
        guard let dtype = tensors["proj_out.weight"].flatMap({ dtypeName($0.dtype) }) else {
            throw notF5("its weights are in a number format Smooth cut can't read")
        }
        return CheckpointSummary(
            layout: layout, dtype: dtype, quantization: quantization, architecture: architecture,
            canonicalNames: names)
    }

    /// Checks a Vocos checkpoint's tensors. Returns the layout and header-to-canonical names.
    public static func vocos(_ header: SafetensorsHeader) throws -> (WeightLayout, [String: String]) {
        let wrong = CueCanMLError("The Vocos weights aren't vocos-mel-24khz, which Smooth cut needs.")
        var tensors: [String: SafetensorsHeader.Entry] = [:]
        var names: [String: String] = [:]
        for (name, entry) in header.entries {
            guard let canonical = VocosNames.canonical(name) else { continue }
            tensors[canonical] = entry
            names[name] = canonical
        }
        let expected = VocosArchitecture().expectedShapes
        guard Set(tensors.keys) == Set(expected.keys) else { throw wrong }
        var layouts = Set<WeightLayout>()
        for (name, shape) in expected {
            guard let entry = tensors[name], dtypeName(entry.dtype) != nil else { throw wrong }
            if let kernel = VocosNames.convolutionKernel(name),
                WeightNames.isPyTorchConvolution(shape: entry.shape, kernel: kernel)
            {
                guard [entry.shape[0], entry.shape[2], entry.shape[1]] == shape else { throw wrong }
                layouts.insert(.pytorch)
            } else {
                guard entry.shape == shape else { throw wrong }
                if VocosNames.convolutionKernel(name) != nil { layouts.insert(.mlx) }
            }
        }
        guard layouts.count == 1, let layout = layouts.first else { throw wrong }
        return (layout, names)
    }
}
