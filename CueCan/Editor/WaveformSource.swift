// Copyright (c) 2026 Jelled Media, LLC.
// Source-available (CueCan Source-Available License, see LICENSE): not open source; no reuse in other products.

import ProjectKit

/// Voice and system audio have independent waveform readers, even on the same take.
enum WaveformSource: Hashable {
    case voice(SourceID)
    case system(SourceID)
}
