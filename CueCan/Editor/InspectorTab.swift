// Copyright (c) 2026 Jelled Media, LLC.
// Source-available (CueCan Source-Available License, see LICENSE): not open source; no reuse in other products.

import Foundation

/// Kinds of inspector controls stay in a fixed place as the project or selection changes.
enum InspectorTab: String, CaseIterable, Identifiable {
    case video, audio, transcript, info

    var id: Self { self }
    var title: String { rawValue.capitalized }
    var symbol: String {
        switch self {
        case .video: "film"
        case .audio: "waveform"
        case .transcript: "text.alignleft"
        case .info: "info.circle"
        }
    }
}
