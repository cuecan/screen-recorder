// Copyright (c) 2026 Jelled Media, LLC.
// Source-available (CueCan Source-Available License, see LICENSE): not open source; no reuse in other products.

import CryptoKit
import Foundation

/// Sampling settings for the infilling ODE.
public struct SamplingDefaults: Sendable, Equatable, Codable {
    public var steps: Int
    public var cfgStrength: Double
    public var swayCoef: Double
    public var seamSeconds: Double

    /// F5-TTS's own defaults, and the 300 ms seam the bake-off settled on (docs/decisions.md, 102).
    public static let builtIn = SamplingDefaults(steps: 32, cfgStrength: 2.0, swayCoef: -1.0, seamSeconds: 0.3)
}

/// The optional `manifest.json` beside the weights.
public struct ModelManifest: Sendable, Decodable {
    public var weightsVersion: String?
    public var steps: Int?
    public var cfgStrength: Double?
    public var swayCoef: Double?
    public var seamSeconds: Double?
}

/// A Smooth cut model folder: F5-TTS v1 Base weights, its character table, and Vocos.
public struct ModelFolder: Sendable {
    public let url: URL
    public let modelURL: URL
    public let vocabulary: Vocabulary
    /// The folder holding `vocos.safetensors` and `vocos_config.yaml`.
    public let vocosURL: URL
    public let summary: CheckpointSummary
    public let vocosLayout: WeightLayout
    public let manifest: ModelManifest?
    public let defaults: SamplingDefaults

    /// The weights file: `model.safetensors`, or else the folder's only other `.safetensors` file besides
    /// Vocos's, so a checkpoint dropped in as published, such as `model_1250000.safetensors`, needs no renaming.
    static func weights(in folder: URL) throws -> URL {
        let named = folder.appending(path: "model.safetensors")
        if FileManager.default.fileExists(atPath: named.path) { return named }
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        let others = names.filter { $0.hasSuffix(".safetensors") && $0 != "vocos.safetensors" && !$0.hasPrefix(".") }
        switch others.count {
        case 0: throw CueCanMLError("The folder has no model.safetensors.")
        case 1: return folder.appending(path: others[0])
        default: throw CueCanMLError("The folder has several .safetensors files. Name the model's model.safetensors.")
        }
    }

    /// Checks a folder without loading its weights. `defaultVocos` is where Vocos is found when the folder
    /// doesn't have its own. Throws a `CueCanMLError` whose message says what's wrong.
    public init(url: URL, defaultVocos: URL?) throws {
        let files = FileManager.default
        var isDirectory: ObjCBool = false
        guard files.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw CueCanMLError("The model folder doesn't exist.")
        }
        self.url = url
        modelURL = try Self.weights(in: url)
        guard files.isReadableFile(atPath: modelURL.path) else {
            throw CueCanMLError("\(modelURL.lastPathComponent) can't be read.")
        }
        summary = try CheckpointCheck.f5(SafetensorsHeader(contentsOf: modelURL))

        let vocabURL = url.appending(path: "vocab.txt")
        if files.fileExists(atPath: vocabURL.path) {
            guard let data = try? Data(contentsOf: vocabURL) else {
                throw CueCanMLError("vocab.txt can't be read.")
            }
            vocabulary = try Vocabulary(data: data)
        } else {
            vocabulary = try Vocabulary.base()
        }
        guard vocabulary.count + 1 == summary.architecture.textEmbeddingRows else {
            throw CueCanMLError(
                "vocab.txt has \(vocabulary.count) characters, but the model was trained on "
                    + "\(summary.architecture.textEmbeddingRows - 1).")
        }

        let manifestURL = url.appending(path: "manifest.json")
        if files.fileExists(atPath: manifestURL.path) {
            guard let data = try? Data(contentsOf: manifestURL),
                let manifest = try? JSONDecoder().decode(ModelManifest.self, from: data)
            else { throw CueCanMLError("manifest.json isn't valid.") }
            self.manifest = manifest
        } else {
            manifest = nil
        }
        var defaults = SamplingDefaults.builtIn
        if let manifest {
            defaults.steps = manifest.steps ?? defaults.steps
            defaults.cfgStrength = manifest.cfgStrength ?? defaults.cfgStrength
            defaults.swayCoef = manifest.swayCoef ?? defaults.swayCoef
            defaults.seamSeconds = manifest.seamSeconds ?? defaults.seamSeconds
        }
        guard defaults.steps > 0, defaults.steps <= 256 else {
            throw CueCanMLError("manifest.json asks for \(defaults.steps) steps; it can be 1 to 256.")
        }
        self.defaults = defaults

        let candidates = [url] + (defaultVocos.map { [$0] } ?? [])
        guard let vocos = candidates.first(where: { files.fileExists(atPath: $0.appending(path: "vocos.safetensors").path) })
        else {
            throw CueCanMLError("Vocos isn't in the folder, and the default Vocos wasn't found.")
        }
        try Self.checkVocosConfig(vocos.appending(path: "vocos_config.yaml"))
        vocosURL = vocos
        vocosLayout = try CheckpointCheck.vocos(SafetensorsHeader(contentsOf: vocos.appending(path: "vocos.safetensors"))).0
    }

    /// Checks that `vocos_config.yaml` describes vocos-mel-24khz, the vocoder F5-TTS v1 Base was trained with.
    static func checkVocosConfig(_ url: URL) throws {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else {
            throw CueCanMLError("Vocos has no vocos_config.yaml.")
        }
        let required = [
            "sample_rate": "24000", "n_fft": "1024", "hop_length": "256", "n_mels": "100", "padding": "center",
            "input_channels": "100", "dim": "512", "intermediate_dim": "1536", "num_layers": "8",
        ]
        var values: [String: Set<String>] = [:]
        for line in text.split(whereSeparator: \.isNewline) {
            let parts = line.split(separator: ":", maxSplits: 1)
            guard parts.count == 2 else { continue }
            let key = parts[0].trimmingCharacters(in: .whitespaces)
            let value = parts[1].split(separator: "#").first.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
            values[key, default: []].insert(value)
        }
        for (key, value) in required where values[key] != [value] {
            throw CueCanMLError("The Vocos settings aren't vocos-mel-24khz, which Smooth cut needs.")
        }
    }

    /// The text that goes into the weights version for the quantization.
    public var quantizationMode: String { summary.quantization?.mode ?? "none" }

    /// The manifest's `weightsVersion`, or else a SHA-256 over the weights, the character table and the
    /// quantization, so changing any of them makes every bridge rendered with the old ones stale.
    public func weightsVersion() throws -> String {
        if let version = manifest?.weightsVersion, !version.isEmpty { return version }
        return try Self.fingerprint(model: modelURL, vocabulary: vocabulary.data, quantization: quantizationMode)
    }

    /// SHA-256 over the model file's bytes, then the vocabulary's, then the quantization mode in UTF-8.
    public static func fingerprint(model: URL, vocabulary: Data, quantization: String) throws -> String {
        guard let handle = try? FileHandle(forReadingFrom: model) else {
            throw CueCanMLError("model.safetensors can't be read.")
        }
        defer { try? handle.close() }
        var hash = SHA256()
        while let chunk = try handle.read(upToCount: 8 << 20), !chunk.isEmpty {
            hash.update(data: chunk)
        }
        hash.update(data: vocabulary)
        hash.update(data: Data(quantization.utf8))
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
