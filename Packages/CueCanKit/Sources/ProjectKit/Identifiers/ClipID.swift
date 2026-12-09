// Copyright (c) 2026 Jelled Media, LLC.
// Source-available (CueCan Source-Available License, see LICENSE): not open source; no reuse in other products.

/// A clip on the edit's timeline, such as `c_3`.
public struct ClipID: PrefixedID {
    public static let prefix = "c"
    public let number: Int
    public init(number: Int) { self.number = number }
}
