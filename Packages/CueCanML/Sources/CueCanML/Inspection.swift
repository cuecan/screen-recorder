// Copyright (c) 2026 Jelled Media, LLC.
// Source-available (CueCan Source-Available License, see LICENSE): not open source; no reuse in other products.

import Foundation

/// What `cuecan-ml inspect-model` reports: whether a folder can run Smooth cut, and if not, why.
public struct Inspection: Sendable, Encodable {
    public var readable: Bool
    public var modelPath: String
    public var reason: String?
    public var vocosPath: String?
    public var weightsVersion: String?
    public var layout: WeightLayout?
    public var dtype: String?
    public var quantization: Quantization?
    public var vocabSize: Int?
    public var defaults: SamplingDefaults?

    /// Checks `folder` without loading its weights.
    public static func inspect(folder: URL, defaultVocos: URL?) -> Inspection {
        var result = Inspection(readable: false, modelPath: folder.path)
        do {
            let model = try ModelFolder(url: folder, defaultVocos: defaultVocos)
            result.weightsVersion = try model.weightsVersion()
            result.readable = true
            result.vocosPath = model.vocosURL.path
            result.layout = model.summary.layout
            result.dtype = model.summary.dtype
            result.quantization = model.summary.quantization
            result.vocabSize = model.vocabulary.count
            result.defaults = model.defaults
        } catch let error as CueCanMLError {
            result.reason = error.message
        } catch {
            result.reason = "The model folder can't be read."
        }
        return result
    }

    enum CodingKeys: String, CodingKey {
        case readable, modelPath, reason, vocosPath, weightsVersion, layout, dtype, quantization, vocabSize, defaults
    }

    /// A readable folder lists everything, with `quantization` as `null` when there's none; an unreadable one
    /// gives only the path and the reason.
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(readable, forKey: .readable)
        try c.encode(modelPath, forKey: .modelPath)
        if readable {
            try c.encodeIfPresent(vocosPath, forKey: .vocosPath)
            try c.encodeIfPresent(weightsVersion, forKey: .weightsVersion)
            try c.encodeIfPresent(layout, forKey: .layout)
            try c.encodeIfPresent(dtype, forKey: .dtype)
            if let quantization { try c.encode(quantization, forKey: .quantization) } else {
                try c.encodeNil(forKey: .quantization)
            }
            try c.encodeIfPresent(vocabSize, forKey: .vocabSize)
            try c.encodeIfPresent(defaults, forKey: .defaults)
        } else {
            try c.encode(reason ?? "The model folder can't be read.", forKey: .reason)
        }
    }

    /// A few lines for a person.
    public var summary: String {
        guard readable else { return "Not readable: \(reason ?? "")\n  \(modelPath)" }
        var lines = [
            "Readable: F5-TTS v1 Base",
            "  model:    \(modelPath)",
            "  vocos:    \(vocosPath ?? "")",
            "  version:  \(weightsVersion ?? "")",
            "  weights:  \(dtype ?? "") (\(layout?.rawValue ?? "") layout)"
                + (quantization.map { ", \($0.bits)-bit, groups of \($0.groupSize)" } ?? ""),
            "  vocab:    \(vocabSize ?? 0) characters",
        ]
        if let defaults {
            lines.append(
                "  sampling: \(defaults.steps) steps, guidance \(defaults.cfgStrength), sway \(defaults.swayCoef), "
                    + "seam \(defaults.seamSeconds) s")
        }
        return lines.joined(separator: "\n")
    }

    public static func json<T: Encodable>(_ value: T) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(value), let text = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return text
    }
}
