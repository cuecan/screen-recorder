// Copyright (c) 2026 Jelled Media, LLC.
// Source-available (CueCan Source-Available License, see LICENSE): not open source; no reuse in other products.

import Foundation

/// The app's launches and quits in the log, so a run that ended some other way can be told apart.
public extension AppLog {
    /// How a launch line's message begins.
    static let launchedMark = "launched:"
    /// The whole message of a quit line.
    static let quitMark = "quit"

    /// Writes the launch line. `details` is the version, the system and whatever else is worth knowing once
    /// per run.
    func launched(_ details: String) {
        info(.app, "\(Self.launchedMark) \(details)")
    }

    /// Writes the quit line: the app was asked to quit and did.
    func quit() {
        info(.app, Self.quitMark)
    }

    /// Whether the app's last launch in these lines was never followed by a quit: a crash, a force quit, or
    /// the Mac going down. Read it before writing this run's launch line.
    ///
    /// It can't say which of those happened, and it says nothing when the earlier launch has left the log.
    static func lastRunEndedUnexpectedly(in lines: [String]) -> Bool {
        let app = "[app] [\(Category.app.rawValue)] [\(Level.info.rawValue)] "
        guard let launch = lines.lastIndex(where: { $0.contains(app + launchedMark) }) else { return false }
        return !lines[lines.index(after: launch)...].contains { $0.hasSuffix(app + quitMark) }
    }
}
