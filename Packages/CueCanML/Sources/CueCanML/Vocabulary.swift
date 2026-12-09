// Copyright (c) 2026 Jelled Media, LLC.
// Source-available (CueCan Source-Available License, see LICENSE): not open source; no reuse in other products.

import Foundation

/// F5-TTS's character table: each line of `vocab.txt` is one entry, and its line number is the token.
///
/// Parsed exactly as F5's `get_tokenizer` reads it in Python, because the model's text embedding was trained
/// against those numbers: the file is read with universal newlines, each line loses its last character (the
/// newline, or the last real character on a final line without one), and a repeated entry keeps its last line.
public struct Vocabulary: Sendable {
    /// The token for each entry.
    public let tokens: [String: Int32]
    /// The number of distinct entries. The model's text embedding has one more row, for padding.
    public var count: Int { tokens.count }
    /// The file's bytes, which go into the weights version.
    public let data: Data

    /// Reads a `vocab.txt`.
    public init(data: Data) throws {
        guard let text = String(data: data, encoding: .utf8) else {
            throw CueCanMLError("vocab.txt isn't UTF-8 text.")
        }
        var lines: [[Unicode.Scalar]] = []
        var current: [Unicode.Scalar] = []
        var previousWasReturn = false
        for scalar in text.unicodeScalars {
            if scalar == "\n" && previousWasReturn {
                previousWasReturn = false
                continue
            }
            previousWasReturn = scalar == "\r"
            if scalar == "\n" || scalar == "\r" {
                current.append("\n")
                lines.append(current)
                current = []
            } else {
                current.append(scalar)
            }
        }
        if !current.isEmpty { lines.append(current) }

        var tokens: [String: Int32] = [:]
        for (index, line) in lines.enumerated() {
            var entry = String.UnicodeScalarView()
            entry.append(contentsOf: line.dropLast())
            tokens[String(entry)] = Int32(index)
        }
        guard !tokens.isEmpty else { throw CueCanMLError("vocab.txt is empty.") }
        self.tokens = tokens
        self.data = data
    }

    /// The standard F5-TTS v1 Base table, for a model folder without its own `vocab.txt`.
    public static func base() throws -> Vocabulary {
        guard let data = Data(base64Encoded: BaseVocabulary.base64, options: .ignoreUnknownCharacters) else {
            throw CueCanMLError("The built-in vocabulary is damaged.")
        }
        return try Vocabulary(data: data)
    }

    /// The tokens for a transcript, one per Unicode scalar, the way F5's `list_str_to_idx` does it: a character
    /// that isn't in the table becomes token 0, the same as a space.
    public func encode(_ text: String) -> [Int32] {
        text.unicodeScalars.map { tokens[String($0)] ?? 0 }
    }
}

/// An error with a message a creator can read.
public struct CueCanMLError: LocalizedError, Sendable, Equatable {
    /// One plain sentence saying what went wrong.
    public let message: String

    public init(_ message: String) { self.message = message }

    public var errorDescription: String? { message }
}
