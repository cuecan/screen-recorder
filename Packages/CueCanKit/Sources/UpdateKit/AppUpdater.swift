// Copyright (c) 2026 Jelled Media, LLC.
// Source-available (CueCan Source-Available License, see LICENSE): not open source; no reuse in other products.

import Foundation
import Sparkle

/// Updates (docs/decisions.md, 91, 97 and 100): a thin layer on Sparkle.
///
/// Official builds start Sparkle so it looks for updates about once a day without asking first
/// (`SUEnableAutomaticChecks`); Check for Updates… looks at once. Nothing about the Mac is sent.
/// Self-compiled builds pass `enabled: false`, which never starts Sparkle so a locally signed copy
/// won't try to install updates signed by a different Apple team.
@MainActor
public final class AppUpdater {
    /// Whether Sparkle is active for this build (true for official signed releases, false for source builds).
    public let isEnabled: Bool
    private let controller: SPUStandardUpdaterController?
    private let reporter = Reporter()

    /// What a check found or why it failed, in a line, with whether it was a failure. UpdateKit depends on
    /// nothing else here, so the app decides where the line goes.
    public var onEvent: ((_ line: String, _ isFailure: Bool) -> Void)? {
        get { reporter.onEvent }
        set { reporter.onEvent = newValue }
    }

    /// Starts the updater for the running app when `enabled` is true. Call it once, at launch. When it's
    /// false, Sparkle isn't started and nothing checks for updates.
    public init(enabled: Bool = true) {
        self.isEnabled = enabled
        if enabled {
            let controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: reporter, userDriverDelegate: nil)
            controller.updater.sendsSystemProfile = false
            self.controller = controller
        } else {
            self.controller = nil
        }
    }

    /// Passes on what Sparkle reports about each check.
    private final class Reporter: NSObject, SPUUpdaterDelegate {
        var onEvent: ((String, Bool) -> Void)?

        func updater(_ updater: SPUUpdater, didFindValidUpdate item: SUAppcastItem) {
            onEvent?("update found: \(item.displayVersionString) (\(item.versionString))", false)
        }

        func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: (any Error)?) {
            guard let error = error as NSError? else { return }
            // Sparkle reports "you're up to date" as an error of its own.
            if error.domain == SUSparkleErrorDomain, error.code == Int(SUError.noUpdateError.rawValue) {
                onEvent?("update check: up to date", false)
            } else {
                onEvent?("update check failed: \(error.localizedDescription)", true)
            }
        }
    }

    /// Whether CueCan looks for updates, and for news, by itself. On for official builds unless the creator
    /// turns it off in Settings; always false for self-compiled builds.
    public var checksAutomatically: Bool {
        get { controller?.updater.automaticallyChecksForUpdates ?? false }
        set { controller?.updater.automaticallyChecksForUpdates = newValue }
    }

    /// Whether a check can start now: false for self-compiled builds or while a check is already under way.
    public var canCheckForUpdates: Bool { controller?.updater.canCheckForUpdates ?? false }

    /// Looks for a newer version and shows the result, whatever it is.
    public func checkForUpdates() {
        controller?.checkForUpdates(nil)
    }
}
