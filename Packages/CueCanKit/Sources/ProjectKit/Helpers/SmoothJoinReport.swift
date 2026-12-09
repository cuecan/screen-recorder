// Copyright (c) 2026 Jelled Media, LLC.
// Source-available (CueCan Source-Available License, see LICENSE): not open source; no reuse in other products.

import Foundation

/// What a pass making smoothed cuts' seams did (`cuecan --machine smooth-joins`; docs/decisions.md, 102).
public struct SmoothJoinReport: Codable, Sendable, Equatable {
    /// The clips whose cut got a new seam, and how many already had theirs.
    public var made: [ClipID] = []
    public var alreadyMade: Int = 0
    /// Smoothed cuts that play plain, and why, in words a creator understands.
    public var skipped: [ClipID: String] = [:]
    /// Seams that couldn't be made, and why.
    public var failures: [ClipID: String] = [:]
    /// Why no seam could be made at all, such as the model missing.
    public var modelProblem: String?

    public init() {}

    /// Everything that went wrong, or nil when nothing did.
    public var problem: String? {
        if let modelProblem { return modelProblem }
        guard !failures.isEmpty else { return nil }
        return failures.sorted { $0.key < $1.key }.map { "\($0.key): \($0.value)" }.joined(separator: "\n")
    }
}
