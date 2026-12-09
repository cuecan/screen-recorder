// Copyright (c) 2026 Jelled Media, LLC.
// Source-available (CueCan Source-Available License, see LICENSE): not open source; no reuse in other products.

/// What CueCan puts on screen when it opens.
///
/// It's a recorder first, so it opens ready to record: the recording setup, with Projects one close away.
/// The first-run setup comes before anything can record, and a beta that has ended records nothing new, so
/// it opens on what's already recorded.
public enum LaunchScreen: Equatable, Sendable {
    /// The first-run window: access, then the speech models.
    case accessSetup
    /// The recording setup, on the format used last.
    case recordingSetup
    /// The projects window.
    case projects

    public static func first(needsAccessSetup: Bool, betaHasEnded: Bool) -> LaunchScreen {
        if needsAccessSetup { return .accessSetup }
        return betaHasEnded ? .projects : .recordingSetup
    }
}
