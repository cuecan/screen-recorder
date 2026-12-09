// Copyright (c) 2026 Jelled Media, LLC.
// Source-available (CueCan Source-Available License, see LICENSE): not open source; no reuse in other products.

import Foundation

/// The terminal result of a processing pass, including every source that failed.
public struct ProcessingReport: Codable, Sendable, Equatable {
    public var transcribed: [SourceID] = []
    public var spelled: [SourceID] = []
    public var cleaned: [SourceID] = []
    public var screensRead: [SourceID] = []
    public var failures: [SourceID: String] = [:]
    /// The smoothed cuts' seams made after processing, when the edit smooths any (docs/decisions.md, 102).
    public var smoothJoins: SmoothJoinReport?
    public init() {}
    public var problem: String? {
        let sources = failures.sorted { $0.key < $1.key }.map { "\($0.key): \($0.value)" }
        let all = sources + [smoothJoins?.problem].compactMap { $0 }
        return all.isEmpty ? nil : all.joined(separator: "\n")
    }
}
