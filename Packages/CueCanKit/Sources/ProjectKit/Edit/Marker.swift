// Copyright (c) 2026 Jelled Media, LLC.
// Source-available (CueCan Source-Available License, see LICENSE): not open source; no reuse in other products.

import Foundation

/// A marker on the edit's timeline, such as `m_2`.
public struct MarkerID: PrefixedID {
    public static let prefix = "m"
    public let number: Int
    public init(number: Int) { self.number = number }
}

/// A named or unnamed point in a source's time (M in the editor), stored in `edit.json` so it follows
/// every cut and is covered by Undo.
public struct Marker: Codable, Equatable, Sendable, Identifiable {
    public let id: MarkerID
    public var source: SourceID
    /// The moment in `source` time, in seconds.
    public var time: TimeInterval
    /// An optional note or chapter title.
    public var label: String?

    public init(id: MarkerID, source: SourceID, time: TimeInterval, label: String? = nil) {
        self.id = id
        self.source = source
        self.time = time
        self.label = label
    }
}
