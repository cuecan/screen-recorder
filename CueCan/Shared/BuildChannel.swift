// Copyright (c) 2026 Jelled Media, LLC.
// Source-available (CueCan Source-Available License, see LICENSE): not open source; no reuse in other products.

/// Whether this copy is an official signed release or built from source (docs/decisions.md, 100).
///
/// `scripts/release.sh` sets `CUECAN_OFFICIAL_BUILD`. A build from Xcode leaves it unset so
/// Sparkle doesn't try to install updates signed by a different Apple team.
enum BuildChannel {
    #if CUECAN_OFFICIAL_BUILD
    static let isOfficial = true
    #else
    static let isOfficial = false
    #endif

    /// Whether Sparkle automatic updates are enabled for this build.
    static var enablesAutoUpdates: Bool { isOfficial }
}
