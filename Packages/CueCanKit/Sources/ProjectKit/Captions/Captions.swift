// Copyright (c) 2026 Jelled Media, LLC.
// Source-available (CueCan Source-Available License, see LICENSE): not open source; no reuse in other products.

import Foundation

/// A JSON value stored in sparse caption style overrides, so edits keep only the fields they override
/// without freezing untouched catalog defaults.
public enum JSONValue: Codable, Hashable, Sendable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Double.self) {
            self = .number(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([JSONValue].self) {
            self = .array(value)
        } else if let value = try? container.decode([String: JSONValue].self) {
            self = .object(value)
        } else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unsupported JSON value.")
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null: try container.encodeNil()
        case .bool(let value): try container.encode(value)
        case .number(let value): try container.encode(value)
        case .string(let value): try container.encode(value)
        case .array(let value): try container.encode(value)
        case .object(let value): try container.encode(value)
        }
    }

    /// Recursively merges an incoming object patch onto an existing override map, preserving explicit `.null`
    /// values so removing an optional sub-part (such as `lettering.shadow`) persists across reloads.
    static func mergeObjects(_ base: [String: JSONValue], _ incoming: [String: JSONValue]) -> [String: JSONValue] {
        var merged = base
        for (key, value) in incoming {
            if case .object(let next) = value, case .object(let existing) = merged[key] {
                merged[key] = .object(mergeObjects(existing, next))
            } else {
                merged[key] = value
            }
        }
        return merged
    }
}

/// Animated captions in `edit.json` (docs/decisions.md, 80): a catalog style name, optional sparse style
/// overrides, timing, plus the words emphasised and where lines break, by word id. Whether a clip shows them
/// is the clip's own (``ClipLook/captions``), with the same rules as its camera side: a split copies it, and
/// several clips change together.
///
/// Nothing here is set once for the video and again for the Short (docs/decisions.md, 77). The catalog preset
/// resolves its values for each shape on demand so tuning a preset reaches existing edits; any sparse
/// `styleOverrides` merge onto both shapes alike.
///
/// They're never a rendered video: the compositor draws them from the transcript with the fixes laid over it,
/// through every cut, speed change and freeze, so they're a function of the edit and the time, and a cut or a
/// word fix moves them for free.
public struct Captions: Codable, Equatable, Sendable {
    /// How captions look and when words show, as one shape draws them.
    public struct Setting: Equatable, Sendable {
        public var style: CaptionStyle
        public var timing: CaptionTiming

        public init(style: CaptionStyle, timing: CaptionTiming = CaptionTiming()) {
            self.style = style
            self.timing = timing
        }
    }

    public static let defaultPreset = CaptionStyle.pop(for: .landscape).name

    /// The catalog style's name (such as "Pop" or "Highlight").
    public private(set) var preset: String
    /// Sparse JSON overrides merged onto the catalog style for both shapes (from `set_captions`'s
    /// `style_changes`). Nil when using the catalog preset as-is.
    public private(set) var styleOverrides: [String: JSONValue]?
    public var timing: CaptionTiming
    /// Words drawn emphasised, in id order.
    public var emphasis: [WordID]
    /// Words that start a new line, in id order.
    public var lineBreaks: [WordID]

    public init(
        preset: String = Captions.defaultPreset,
        styleOverrides: [String: JSONValue]? = nil,
        timing: CaptionTiming = CaptionTiming(),
        emphasis: [WordID] = [],
        lineBreaks: [WordID] = []
    ) {
        self.preset = CaptionStyle.named(preset, for: .landscape)?.name ?? Self.defaultPreset
        self.styleOverrides = styleOverrides?.isEmpty == true ? nil : styleOverrides
        self.timing = timing
        self.emphasis = emphasis
        self.lineBreaks = lineBreaks
    }

    /// The catalog's first style, as each shape draws it.
    public static var standard: PerOutput<CaptionStyle> {
        PerOutput(landscape: .pop(for: .landscape), vertical: .pop(for: .vertical))
    }

    /// The resolved style for both shapes, applying any sparse `styleOverrides` over the catalog preset.
    public var style: PerOutput<CaptionStyle> {
        PerOutput(landscape: resolvedStyle(for: .landscape), vertical: resolvedStyle(for: .vertical))
    }

    private func resolvedStyle(for output: OutputShape) -> CaptionStyle {
        let base = CaptionStyle.named(preset, for: output) ?? .pop(for: output)
        guard let styleOverrides, !styleOverrides.isEmpty,
              let patch = try? JSONEncoder().encode(styleOverrides),
              let resolved = try? base.changing(with: patch) else { return base }
        return resolved
    }

    /// The style and timing as one shape draws them.
    public subscript(output: OutputShape) -> Setting {
        Setting(style: resolvedStyle(for: output), timing: timing)
    }

    /// The style's name.
    public var styleName: String { preset }

    /// Why these captions can't be drawn, or nil when they can.
    public var problem: String? {
        guard CaptionStyle.named(preset, for: .landscape) != nil else {
            return "there's no caption style named “\(preset)”."
        }
        if let styleOverrides, !styleOverrides.isEmpty {
            guard let patch = try? JSONEncoder().encode(styleOverrides) else {
                return "the caption style overrides couldn't be encoded."
            }
            for output in OutputShape.allCases {
                let base = CaptionStyle.named(preset, for: output) ?? .pop(for: output)
                do {
                    let resolved = try base.changing(with: patch)
                    if let problem = resolved.problem { return problem }
                } catch {
                    return (error as? LocalizedError)?.errorDescription ?? "\(error)"
                }
            }
        }
        return nil
    }

    /// Chooses a catalog style by name, ignoring case, and clears any prior `styleOverrides`. False when
    /// there's no such style.
    @discardableResult
    public mutating func setStyle(named name: String) -> Bool {
        guard let landscape = CaptionStyle.named(name, for: .landscape) else { return false }
        preset = landscape.name
        styleOverrides = nil
        return true
    }

    /// Changes some of the style's values, in both shapes alike (``CaptionStyle/changing(with:)``).
    public mutating func changeStyle(with changes: Data) throws {
        guard let parsed = try? JSONDecoder().decode([String: JSONValue].self, from: changes) else {
            throw CaptionStyleError.notAnObject
        }
        let merged = JSONValue.mergeObjects(styleOverrides ?? [:], parsed)
        let encoded = try JSONEncoder().encode(merged)
        for output in OutputShape.allCases {
            let base = CaptionStyle.named(preset, for: output) ?? .pop(for: output)
            _ = try base.changing(with: encoded)
        }
        styleOverrides = merged.isEmpty ? nil : merged
    }

    /// Adds words to the emphasis, or takes them out.
    public mutating func setEmphasis(_ words: some Sequence<WordID>, on: Bool) {
        emphasis = Self.updated(emphasis, words, on: on)
    }

    /// Makes these words start a line, or not.
    public mutating func setLineBreaks(before words: some Sequence<WordID>, on: Bool) {
        lineBreaks = Self.updated(lineBreaks, words, on: on)
    }

    private static func updated(_ list: [WordID], _ words: some Sequence<WordID>, on: Bool) -> [WordID] {
        var set = Set(list)
        if on { set.formUnion(words) } else { set.subtract(words) }
        return set.sorted { $0.number < $1.number }
    }

    private enum CodingKeys: String, CodingKey { case preset, styleOverrides, timing, emphasis, lineBreaks }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let decodedPreset = try container.decode(String.self, forKey: .preset)
        preset = CaptionStyle.named(decodedPreset, for: .landscape)?.name ?? decodedPreset
        let overrides = try container.decodeIfPresent([String: JSONValue].self, forKey: .styleOverrides)
        styleOverrides = overrides?.isEmpty == true ? nil : overrides
        timing = try container.decodeIfPresent(CaptionTiming.self, forKey: .timing) ?? CaptionTiming()
        emphasis = try container.decodeIfPresent([WordID].self, forKey: .emphasis) ?? []
        lineBreaks = try container.decodeIfPresent([WordID].self, forKey: .lineBreaks) ?? []
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(preset, forKey: .preset)
        if let styleOverrides, !styleOverrides.isEmpty { try container.encode(styleOverrides, forKey: .styleOverrides) }
        if timing != CaptionTiming() { try container.encode(timing, forKey: .timing) }
        if !emphasis.isEmpty { try container.encode(emphasis, forKey: .emphasis) }
        if !lineBreaks.isEmpty { try container.encode(lineBreaks, forKey: .lineBreaks) }
    }
}

/// When caption words are shown, against the transcript's times (docs/design.md, "Captions").
///
/// A word is shown when the transcript says it starts. Those starts come from the timing model and are kept
/// out of silences when a take is transcribed (docs/decisions.md, 95), so captions no longer look for a
/// word's sound themselves: the "Start words on their sound" option, which did that from the levels for
/// words after a pause and could land on a consonant's closure, is gone.
public struct CaptionTiming: Codable, Equatable, Sendable {
    /// Shows every word this much earlier, in seconds. Negative shows them later.
    public var lead: TimeInterval

    public init(lead: TimeInterval = 0) {
        self.lead = lead
    }
}

extension Edit {
    /// Whether any clip shows captions.
    public var showsCaptions: Bool { main.contains { $0.look.captions } }

    /// Turns captions on or off for these clips, or for every clip when `clips` is nil.
    public mutating func setCaptions(_ on: Bool, for clips: Set<ClipID>? = nil) {
        for index in main.indices where clips?.contains(main[index].id) ?? true {
            main[index].look.captions = on
        }
    }
}
