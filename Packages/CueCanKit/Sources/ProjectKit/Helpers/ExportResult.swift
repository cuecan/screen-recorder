// Copyright (c) 2026 Jelled Media, LLC.
// Source-available (CueCan Source-Available License, see LICENSE): not open source; no reuse in other products.

import Foundation

/// Files actually written by an export, and warnings that must remain visible to its caller.
public struct ExportResult: Codable, Sendable, Equatable {
    public let files: [URL]
    public let warnings: [String]
    public init(files: [URL], warnings: [String] = []) {
        self.files = files
        self.warnings = warnings
    }
}
