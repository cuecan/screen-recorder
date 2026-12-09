// Copyright (c) 2026 Jelled Media, LLC.
// Source-available (CueCan Source-Available License, see LICENSE): not open source; no reuse in other products.

import Foundation
import MLX
import MLXNN

/// A model folder's weights, loaded and ready to run.
public final class LoadedModel {
    public let folder: ModelFolder
    public let dit: F5DiT
    public let vocos: Vocos
    /// The type the DiT runs in: the type of its unquantized weights.
    public let computeType: DType

    /// Loads the DiT and Vocos. The folder has already been checked, so a failure here means a damaged file.
    public init(folder: ModelFolder) throws {
        self.folder = folder
        let summary = folder.summary
        dit = F5DiT(summary.architecture)
        if let q = summary.quantization {
            Self.quantizeLayers(of: dit, quantization: q)
        }
        let (arrays, _) = try Self.read(folder.modelURL, what: folder.modelURL.lastPathComponent)
        var parameters: [String: MLXArray] = [:]
        for (name, array) in arrays {
            guard let canonical = summary.canonicalNames[name] else { continue }
            var array = array
            if summary.layout == .pytorch, let kernel = WeightNames.convolutionKernel(canonical),
                WeightNames.isPyTorchConvolution(shape: array.shape, kernel: kernel)
            {
                array = array.transposed(0, 2, 1)
            }
            parameters[WeightNames.modulePath(forCanonical: canonical)] = array
        }
        try Self.apply(parameters, to: dit, what: folder.modelURL.lastPathComponent)

        vocos = Vocos()
        let vocosFile = folder.vocosURL.appending(path: "vocos.safetensors")
        let (vocosLayout, vocosNames) = try CheckpointCheck.vocos(SafetensorsHeader(contentsOf: vocosFile))
        let (vocosArrays, _) = try Self.read(vocosFile, what: "vocos.safetensors")
        var vocosParameters: [String: MLXArray] = [:]
        for (name, array) in vocosArrays {
            guard let canonical = vocosNames[name] else { continue }
            var array = array.asType(.float32)
            if vocosLayout == .pytorch, let kernel = VocosNames.convolutionKernel(canonical),
                WeightNames.isPyTorchConvolution(shape: array.shape, kernel: kernel)
            {
                array = array.transposed(0, 2, 1)
            }
            vocosParameters[canonical] = array
        }
        try Self.apply(vocosParameters, to: vocos, what: "vocos.safetensors")

        computeType = ["float16": .float16, "bfloat16": .bfloat16][summary.dtype] ?? .float32
        eval(dit, vocos)
    }

    static func read(_ url: URL, what: String) throws -> ([String: MLXArray], [String: String]) {
        do {
            return try loadArraysAndMetadata(url: url)
        } catch {
            throw CueCanMLError("\(what) can't be loaded.")
        }
    }

    static func apply(_ parameters: [String: MLXArray], to module: Module, what: String) throws {
        do {
            try module.update(parameters: ModuleParameters.unflattened(parameters), verify: [.all])
        } catch {
            throw CueCanMLError("\(what) doesn't fit the model: \(error).")
        }
    }

    /// Swaps the transformer blocks' linear layers for quantized ones, so quantized weights load into them.
    public static func quantizeLayers(of dit: F5DiT, quantization q: Quantization) {
        let filter: (String, Module) -> (groupSize: Int, bits: Int, mode: QuantizationMode)? = { path, module in
            guard module is Linear, F5Architecture.isQuantizable(WeightNames.canonical(forModulePath: path))
            else { return nil }
            return (groupSize: q.groupSize, bits: q.bits, mode: .affine)
        }
        quantize(model: dit, filter: filter)
    }

    /// The DiT's weights under their canonical names, in MLX's layout: what `cuecan-ml quantize` writes.
    public func canonicalWeights() -> [String: MLXArray] {
        var result: [String: MLXArray] = [:]
        for (path, array) in dit.parameters().flattened() {
            result[WeightNames.canonical(forModulePath: path)] = array
        }
        return result
    }
}
