// Copyright (c) 2026 Jelled Media, LLC.
// Source-available (CueCan Source-Available License, see LICENSE): not open source; no reuse in other products.

import Foundation

/// Cleanup and Voice for one mic source, or the project's default for all of them.
public struct SourceAudioSettings: Codable, Equatable, Sendable {
    public var cleanup: CleanupSettings
    public var voice: VoiceSettings

    public init(cleanup: CleanupSettings = CleanupSettings(), voice: VoiceSettings = VoiceSettings()) {
        self.cleanup = cleanup
        self.voice = voice
    }
}
