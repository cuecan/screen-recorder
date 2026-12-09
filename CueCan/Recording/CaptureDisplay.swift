// Copyright (c) 2026 Jelled Media, LLC.
// Source-available (CueCan Source-Available License, see LICENSE): not open source; no reuse in other products.

import AppKit

/// The display choices are refreshed from AppKit, with point sizes to distinguish matching monitors.
struct CaptureDisplay: Identifiable {
    let id: CGDirectDisplayID
    let name: String
    let width: Int
    let height: Int
}

