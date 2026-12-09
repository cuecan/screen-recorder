// Copyright (c) 2026 Jelled Media, LLC.
// Source-available (CueCan Source-Available License, see LICENSE): not open source; no reuse in other products.

import Foundation
import Testing

@testable import CueCanML

/// Writes `.safetensors` files whose header is real and whose data is a sparse hole, so a full-size
/// F5-TTS checkpoint costs no disk and no time.
enum FakeCheckpoint {
    typealias Tensor = (name: String, dtype: String, shape: [Int])

    static func bytes(_ dtype: String) -> Int { ["F32": 4, "U32": 4, "F16": 2, "BF16": 2][dtype] ?? 1 }

    static func write(_ tensors: [Tensor], to url: URL, metadata: [String: String] = [:]) throws {
        var header: [String: Any] = [:]
        if !metadata.isEmpty { header["__metadata__"] = metadata }
        var offset = 0
        for t in tensors {
            let size = t.shape.reduce(1, *) * bytes(t.dtype)
            header[t.name] = ["dtype": t.dtype, "shape": t.shape, "data_offsets": [offset, offset + size]]
            offset += size
        }
        let json = try JSONSerialization.data(withJSONObject: header)
        var data = Data()
        withUnsafeBytes(of: UInt64(json.count).littleEndian) { data.append(contentsOf: $0) }
        data.append(json)
        try data.write(to: url)
        let handle = try FileHandle(forWritingTo: url)
        try handle.truncate(atOffset: UInt64(data.count + offset))
        try handle.close()
    }

    /// F5-TTS v1 Base as a raw PyTorch EMA checkpoint names it: `ema_model.transformer.` prefixes, the
    /// counters, the rotary buffer, and `[out, in, kernel]` convolutions.
    static func pytorchF5(rows: Int, dtype: String = "F16") -> [Tensor] {
        var tensors: [Tensor] = [("initted", "BOOL", []), ("step", "I64", [])]
        tensors.append(("ema_model.transformer.rotary_embed.inv_freq", "F32", [32]))
        for (name, shape) in F5Architecture(textEmbeddingRows: rows).expectedShapes {
            var shape = shape
            if let kernel = WeightNames.convolutionKernel(name) { shape = [shape[0], shape[2], kernel] }
            tensors.append(("ema_model.transformer.\(name)", dtype, shape))
        }
        return tensors
    }

    static func vocos() -> [Tensor] {
        var tensors: [Tensor] = [("feature_extractor.mel_spec.mel_scale.fb", "F32", [513, 100])]
        for (name, shape) in VocosArchitecture().expectedShapes {
            var shape = shape
            if let kernel = VocosNames.convolutionKernel(name) { shape = [shape[0], shape[2], kernel] }
            tensors.append((name, "F32", shape))
        }
        return tensors
    }

    static let vocosConfig = """
        feature_extractor:
          class_path: vocos.feature_extractors.MelSpectrogramFeatures
          init_args:
            sample_rate: 24000
            n_fft: 1024
            hop_length: 256
            n_mels: 100
            padding: center
        backbone:
          class_path: vocos.models.VocosBackbone
          init_args:
            input_channels: 100
            dim: 512
            intermediate_dim: 1536
            num_layers: 8
        head:
          class_path: vocos.heads.ISTFTHead
          init_args:
            dim: 512
            n_fft: 1024
            hop_length: 256
            padding: center
        """

    /// A folder with a full-size F5 checkpoint for the base vocabulary, Vocos, and a manifest whose version
    /// spares the test hashing a sparse file.
    static func folder(model: [Tensor]? = nil, vocos: Bool = true, manifest: String? = nil) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "cuecan-ml-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        try write(model ?? pytorchF5(rows: 2546), to: url.appending(path: "model.safetensors"))
        if vocos {
            try write(Self.vocos(), to: url.appending(path: "vocos.safetensors"))
            try vocosConfig.write(to: url.appending(path: "vocos_config.yaml"), atomically: true, encoding: .utf8)
        }
        try (manifest ?? #"{"weightsVersion": "test-version", "steps": 16}"#)
            .write(to: url.appending(path: "manifest.json"), atomically: true, encoding: .utf8)
        return url
    }
}

@Suite struct WeightNameTests {
    @Test func prefixesAreStrippedAndCountersIgnored() {
        #expect(WeightNames.canonical("ema_model.transformer.proj_out.weight") == "proj_out.weight")
        #expect(WeightNames.canonical("transformer.proj_out.weight") == "proj_out.weight")
        #expect(WeightNames.canonical("ema_model.proj_out.weight") == "proj_out.weight")
        #expect(WeightNames.canonical("proj_out.weight") == "proj_out.weight")
        for ignored in ["initted", "step", "ema_model.transformer.rotary_embed.inv_freq", "mel_spec.mel_stft.window"] {
            #expect(WeightNames.canonical(ignored) == nil)
        }
    }

    @Test func mlxSequentialLevelsAreDropped() {
        #expect(WeightNames.canonical("transformer.transformer_blocks.3.ff.ff.layers.0.layers.0.weight")
            == "transformer_blocks.3.ff.ff.0.0.weight")
        #expect(WeightNames.canonical("transformer.input_embed.conv_pos_embed.conv1d.layers.2.bias")
            == "input_embed.conv_pos_embed.conv1d.2.bias")
    }

    @Test func modulePathsRoundTrip() {
        for name in F5Architecture(textEmbeddingRows: 2546).expectedShapes.keys {
            #expect(WeightNames.canonical(forModulePath: WeightNames.modulePath(forCanonical: name)) == name)
        }
        #expect(WeightNames.modulePath(forCanonical: "transformer_blocks.0.ff.ff.0.0.weight")
            == "transformer_blocks.0.ff.project_in.weight")
        #expect(WeightNames.modulePath(forCanonical: "input_embed.conv_pos_embed.conv1d.2.weight")
            == "input_embed.conv_pos_embed.conv2.weight")
        #expect(WeightNames.canonical(forModulePath: "transformer_blocks.5.attn.to_out.scales")
            == "transformer_blocks.5.attn.to_out.0.scales")
    }

    @Test func pytorchConvolutionsAreRecognisedByTheirKernel() {
        #expect(WeightNames.isPyTorchConvolution(shape: [1024, 64, 31], kernel: 31))
        #expect(!WeightNames.isPyTorchConvolution(shape: [1024, 31, 64], kernel: 31))
        #expect(WeightNames.isPyTorchConvolution(shape: [512, 1, 7], kernel: 7))
        #expect(!WeightNames.isPyTorchConvolution(shape: [512, 7, 1], kernel: 7))
    }
}

@Suite struct CheckpointCheckTests {
    func header(_ tensors: [FakeCheckpoint.Tensor]) -> SafetensorsHeader {
        var entries: [String: SafetensorsHeader.Entry] = [:]
        for t in tensors { entries[t.name] = .init(dtype: t.dtype, shape: t.shape, byteRange: 0 ..< 0) }
        return SafetensorsHeader(entries: entries)
    }

    @Test func rawPyTorchCheckpointIsF5() throws {
        let summary = try CheckpointCheck.f5(header(FakeCheckpoint.pytorchF5(rows: 3568, dtype: "F32")))
        #expect(summary.layout == .pytorch)
        #expect(summary.dtype == "float32")
        #expect(summary.quantization == nil)
        #expect(summary.architecture.textEmbeddingRows == 3568)
        #expect(summary.canonicalNames["ema_model.transformer.proj_out.weight"] == "proj_out.weight")
        #expect(summary.canonicalNames["initted"] == nil)
    }

    @Test func mlxLayoutCheckpointIsF5() throws {
        let tensors = F5Architecture(textEmbeddingRows: 2546).expectedShapes.map { ($0.key, "F16", $0.value) }
        let summary = try CheckpointCheck.f5(header(tensors))
        #expect(summary.layout == .mlx)
        #expect(summary.dtype == "float16")
    }

    @Test func quantizedCheckpointReportsItsBitsAndGroups() throws {
        var tensors: [FakeCheckpoint.Tensor] = []
        for (name, shape) in F5Architecture(textEmbeddingRows: 2546).expectedShapes {
            let layer = String(name.dropLast(".weight".count))
            if name.hasSuffix(".weight"), shape.count == 2, F5Architecture.isQuantizable(layer) {
                tensors.append((name, "U32", [shape[0], shape[1] * 8 / 32]))
                tensors.append(("\(layer).scales", "F16", [shape[0], shape[1] / 64]))
                tensors.append(("\(layer).biases", "F16", [shape[0], shape[1] / 64]))
            } else {
                tensors.append((name, "F16", shape))
            }
        }
        let summary = try CheckpointCheck.f5(header(tensors))
        #expect(summary.quantization == Quantization(bits: 8, groupSize: 64))
        #expect(summary.quantization?.mode == "affine-8-64")
    }

    @Test func refusesOtherArchitectures() {
        var missing = FakeCheckpoint.pytorchF5(rows: 2546)
        missing.removeAll { $0.name.hasSuffix("transformer_blocks.21.ff.ff.2.bias") }
        #expect(throws: CueCanMLError.self) { try CheckpointCheck.f5(header(missing)) }

        let narrow = FakeCheckpoint.pytorchF5(rows: 2546).map { t in
            t.name.hasSuffix("proj_out.weight") ? (t.name, t.dtype, [80, 1024]) : t
        }
        #expect(throws: CueCanMLError.self) { try CheckpointCheck.f5(header(narrow)) }

        let extra = FakeCheckpoint.pytorchF5(rows: 2546) + [("ema_model.transformer.transformer_blocks.22.attn.to_q.weight", "F16", [1024, 1024])]
        #expect(throws: CueCanMLError.self) { try CheckpointCheck.f5(header(extra)) }
    }

    @Test func vocosInEitherLayout() throws {
        #expect(try CheckpointCheck.vocos(header(FakeCheckpoint.vocos())).0 == .pytorch)
        let mlx = VocosArchitecture().expectedShapes.map { ($0.key, "F32", $0.value) }
        #expect(try CheckpointCheck.vocos(header(mlx)).0 == .mlx)
    }
}

@Suite struct InspectionTests {
    func reason(_ folder: URL, defaultVocos: URL? = nil) -> String? {
        let result = Inspection.inspect(folder: folder, defaultVocos: defaultVocos)
        return result.readable ? nil : result.reason
    }

    @Test func readableFolder() throws {
        let folder = try FakeCheckpoint.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let result = Inspection.inspect(folder: folder, defaultVocos: nil)
        #expect(result.readable)
        #expect(result.weightsVersion == "test-version")
        #expect(result.vocabSize == 2545)
        #expect(result.defaults?.steps == 16)
        #expect(result.defaults?.cfgStrength == 2)
        let json = Inspection.json(result)
        #expect(json.contains(#""quantization":null"#))
        #expect(json.contains(#""layout":"pytorch""#))
    }

    @Test func missingFolderAndModel() throws {
        let nowhere = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        #expect(reason(nowhere) == "The model folder doesn't exist.")
        try FileManager.default.createDirectory(at: nowhere, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: nowhere) }
        #expect(reason(nowhere) == "The folder has no model.safetensors.")
        let json = Inspection.json(Inspection.inspect(folder: nowhere, defaultVocos: nil))
        #expect(json.contains(#""readable":false"#) && json.contains(#""reason":"#))
    }

    @Test func aLoneCheckpointNeedsNoRenaming() throws {
        let folder = try FakeCheckpoint.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let files = FileManager.default
        try files.moveItem(at: folder.appending(path: "model.safetensors"), to: folder.appending(path: "model_1250000.safetensors"))
        #expect(reason(folder) == nil)
        try files.copyItem(at: folder.appending(path: "model_1250000.safetensors"), to: folder.appending(path: "other.safetensors"))
        #expect(reason(folder) == "The folder has several .safetensors files. Name the model's model.safetensors.")
    }

    @Test func damagedModelFile() throws {
        let folder = try FakeCheckpoint.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        try Data("not a checkpoint".utf8).write(to: folder.appending(path: "model.safetensors"))
        #expect(reason(folder) == "model.safetensors is damaged or isn't a safetensors file.")
    }

    @Test func truncatedModelFile() throws {
        let folder = try FakeCheckpoint.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let handle = try FileHandle(forWritingTo: folder.appending(path: "model.safetensors"))
        try handle.truncate(atOffset: 100_000)
        try handle.close()
        #expect(reason(folder) == "model.safetensors is damaged or isn't a safetensors file.")
    }

    @Test func vocabularyThatDoesntFitTheModel() throws {
        let folder = try FakeCheckpoint.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        try " \na\nb\n".write(to: folder.appending(path: "vocab.txt"), atomically: true, encoding: .utf8)
        #expect(reason(folder) == "vocab.txt has 3 characters, but the model was trained on 2545.")
    }

    @Test func vocosFromTheDefaultFolder() throws {
        let folder = try FakeCheckpoint.folder(vocos: false)
        let fallback = try FakeCheckpoint.folder()
        defer {
            try? FileManager.default.removeItem(at: folder)
            try? FileManager.default.removeItem(at: fallback)
        }
        #expect(reason(folder) == "Vocos isn't in the folder, and the default Vocos wasn't found.")
        let result = Inspection.inspect(folder: folder, defaultVocos: fallback)
        #expect(result.readable)
        #expect(result.vocosPath == fallback.path)
    }

    @Test func wrongVocosSettings() throws {
        let folder = try FakeCheckpoint.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        try FakeCheckpoint.vocosConfig.replacingOccurrences(of: "num_layers: 8", with: "num_layers: 12")
            .write(to: folder.appending(path: "vocos_config.yaml"), atomically: true, encoding: .utf8)
        #expect(reason(folder) == "The Vocos settings aren't vocos-mel-24khz, which Smooth cut needs.")
    }

    @Test func badManifest() throws {
        let folder = try FakeCheckpoint.folder(manifest: #"{"steps": "many"}"#)
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(reason(folder) == "manifest.json isn't valid.")
    }

    @Test func notF5() throws {
        var tensors = FakeCheckpoint.pytorchF5(rows: 2546)
        tensors.removeAll { $0.name.hasSuffix("norm_out.linear.weight") }
        let folder = try FakeCheckpoint.folder(model: tensors)
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(reason(folder) == "These weights aren't F5-TTS v1 Base: it has no norm_out.linear.weight.")
    }

    @Test func versionWithoutAManifestHashesModelVocabularyAndQuantization() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let model = folder.appending(path: "model.safetensors")
        try Data("abc".utf8).write(to: model)
        // `printf 'abcdefnone' | shasum -a 256`: the model's bytes, then the vocabulary's, then the mode.
        let version = try ModelFolder.fingerprint(model: model, vocabulary: Data("def".utf8), quantization: "none")
        #expect(version == "a38cfaade7eac9d52c97319df31d1641f45431174e1416a4abe7afa0b058f4bd")
        let changed = try ModelFolder.fingerprint(model: model, vocabulary: Data("def".utf8), quantization: "affine-8-64")
        #expect(changed != version)
    }
}
