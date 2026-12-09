// Copyright (c) 2026 Jelled Media, LLC.
// Source-available (CueCan Source-Available License, see LICENSE): not open source; no reuse in other products.

import Foundation
import ProjectKit

/// Why a source couldn't be transcribed or cleaned. The messages can reach the app and Claude.
public enum ProcessingError: Error, Equatable, Sendable, LocalizedError {
    case noAudio(SourceID)
    case missingFile(URL)
    /// Smooth cut's seams couldn't be made, for this reason.
    case smoothCut(String)

    public var errorDescription: String? {
        switch self {
        case .noAudio(let source):
            "Source \(source) has no sound to transcribe or clean."
        case .missingFile(let url):
            "Couldn't find \(url.lastPathComponent) at \(url.deletingLastPathComponent().path(percentEncoded: false))."
        case .smoothCut(let reason):
            reason
        }
    }
}
