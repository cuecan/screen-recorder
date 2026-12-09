// Copyright (c) 2026 Jelled Media, LLC.
// Source-available (CueCan Source-Available License, see LICENSE): not open source; no reuse in other products.

/// An overlay on the edit's timeline, such as `o_9`.
public struct OverlayID: PrefixedID {
    public static let prefix = "o"
    public let number: Int
    public init(number: Int) { self.number = number }
}
