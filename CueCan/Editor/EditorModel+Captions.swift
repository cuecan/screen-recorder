// Copyright (c) 2026 Jelled Media, LLC.
// Source-available (CueCan Source-Available License, see LICENSE): not open source; no reuse in other products.

import ProjectKit

extension EditorModel {
    /// The clip inspector's shared caption timing, saved as one change in History.
    func setCaptions(_ reason: String, _ body: @escaping (inout Captions) -> Void) {
        change(reason) { edit, _ in body(&edit.captions) }
    }
}
