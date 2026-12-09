// Copyright (c) 2026 Jelled Media, LLC.
// Source-available (CueCan Source-Available License, see LICENSE): not open source; no reuse in other products.

import ProjectKit

/// Opening a take produces either its folder or an actionable failure, never both.
enum ProjectOpenState {
    case opening
    case opened(ProjectFolder)
    case failed(String)
}
