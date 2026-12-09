// Copyright (c) 2026 Jelled Media, LLC.
// Source-available (CueCan Source-Available License, see LICENSE): not open source; no reuse in other products.

import Foundation

/// The audio a clip plays: one track of one source, such as a separate mic synced to the camera.
public struct ClipAudio: Codable, Hashable, Sendable {
    public var source: SourceID
    public var track: SourceTrack.Kind

    public init(source: SourceID, track: SourceTrack.Kind) {
        self.source = source
        self.track = track
    }
}
