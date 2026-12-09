// Copyright (c) 2026 Jelled Media, LLC.
// Source-available (CueCan Source-Available License, see LICENSE): not open source; no reuse in other products.

/// A real silence in a transcript, such as `s_12`. Unique across the whole project.
public struct SilenceID: PrefixedID {
    public static let prefix = "s"
    public let number: Int
    public init(number: Int) { self.number = number }
}
