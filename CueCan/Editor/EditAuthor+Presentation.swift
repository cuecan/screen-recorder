// Copyright (c) 2026 Jelled Media, LLC.
// Source-available (CueCan Source-Available License, see LICENSE): not open source; no reuse in other products.

import ProjectKit
import SwiftUI

extension EditAuthor {
    var symbol: String {
        switch self { case .app: "person.fill"; case .agent: "sparkles"; case .commandLine: "terminal"; case .system: "gearshape" }
    }
    var color: Color { if case .agent = self { .purple } else { .secondary } }
}
