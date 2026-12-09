// Copyright (c) 2026 Jelled Media, LLC.
// Source-available (CueCan Source-Available License, see LICENSE): not open source; no reuse in other products.

import Foundation
import MLX

/// `cuecan-ml quantize`: a copy of a model folder with the transformer blocks' linear layers quantized.
public enum QuantizeRun {
    /// Writes `model.safetensors` (MLX layout, canonical names) into `output`, and copies the character table
    /// and Vocos beside it. A `manifest.json` isn't copied: its version and checksums would describe the
    /// unquantized weights.
    public static func run(model source: URL, output: URL, bits: Int, groupSize: Int, defaultVocos: URL?) throws {
        guard [4, 8].contains(bits) else { throw CueCanMLError("Quantize to 4 or 8 bits.") }
        guard [32, 64, 128].contains(groupSize) else { throw CueCanMLError("The group size can be 32, 64 or 128.") }
        guard source.standardizedFileURL != output.standardizedFileURL else {
            throw CueCanMLError("The output folder has to be a different folder.")
        }
        let folder = try ModelFolder(url: source, defaultVocos: defaultVocos)
        guard folder.summary.quantization == nil else { throw CueCanMLError("These weights are already quantized.") }
        let loaded = try LoadedModel(folder: folder)
        let quantization = Quantization(bits: bits, groupSize: groupSize)
        LoadedModel.quantizeLayers(of: loaded.dit, quantization: quantization)
        let weights = loaded.canonicalWeights()
        eval(Array(weights.values))

        let files = FileManager.default
        try files.createDirectory(at: output, withIntermediateDirectories: true)
        let temporary = output.appending(path: ".model.\(UUID().uuidString).safetensors")
        do {
            try save(
                arrays: weights,
                metadata: [
                    "format": "cuecan-f5-v1-base", "layout": WeightLayout.mlx.rawValue,
                    "quantization": quantization.mode,
                ], url: temporary)
            let destination = output.appending(path: "model.safetensors")
            if files.fileExists(atPath: destination.path) { try files.removeItem(at: destination) }
            try files.moveItem(at: temporary, to: destination)
            let staleManifest = output.appending(path: "manifest.json")
            if files.fileExists(atPath: staleManifest.path) { try files.removeItem(at: staleManifest) }
            for (from, name) in [
                (source, "vocab.txt"), (folder.vocosURL, "vocos.safetensors"), (folder.vocosURL, "vocos_config.yaml"),
            ] {
                let file = from.appending(path: name)
                let target = output.appending(path: name)
                guard files.fileExists(atPath: file.path) else { continue }
                if files.fileExists(atPath: target.path) { try files.removeItem(at: target) }
                try files.copyItem(at: file, to: target)
            }
        } catch {
            try? files.removeItem(at: temporary)
            throw CueCanMLError("The quantized model can't be written: \(error.localizedDescription)")
        }
    }
}
