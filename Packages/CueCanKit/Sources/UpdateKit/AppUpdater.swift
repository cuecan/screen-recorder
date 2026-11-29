import Foundation
import Sparkle

/// Updates (docs/decisions.md, 91 and 97): a thin layer on Sparkle.
///
/// Sparkle looks for updates by itself about once a day, without asking first (`SUEnableAutomaticChecks`);
/// Check for Updates… looks at once. Nothing about the Mac is sent. Each request fetches the feed
/// named by `SUFeedURL` in the app's Info.plist; Sparkle then shows what's new, downloads the update,
/// checks it against `SUPublicEDKey` and installs it.
@MainActor
public final class AppUpdater {
    private let controller: SPUStandardUpdaterController
    private let reporter = Reporter()

    /// What a check found or why it failed, in a line, with whether it was a failure. UpdateKit depends on
    /// nothing else here, so the app decides where the line goes.
    public var onEvent: ((_ line: String, _ isFailure: Bool) -> Void)? {
        get { reporter.onEvent }
        set { reporter.onEvent = newValue }
    }

    /// Starts the updater for the running app. Call it once, at launch.
    public init() {
        controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: reporter, userDriverDelegate: nil)
        controller.updater.sendsSystemProfile = false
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

    /// Whether CueCan looks for updates, and for news, by itself. On unless the creator turns it off in
    /// Settings.
    public var checksAutomatically: Bool {
        get { controller.updater.automaticallyChecksForUpdates }
        set { controller.updater.automaticallyChecksForUpdates = newValue }
    }

    /// Whether a check can start now: false while one is already under way.
    public var canCheckForUpdates: Bool { controller.updater.canCheckForUpdates }

    /// Looks for a newer version and shows the result, whatever it is.
    public func checkForUpdates() {
        controller.checkForUpdates(nil)
    }
}
