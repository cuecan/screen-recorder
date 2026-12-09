// Copyright (c) 2026 Jelled Media, LLC.
// Source-available (CueCan Source-Available License, see LICENSE): not open source; no reuse in other products.

import AppKit
import ProjectKit
import RecorderKit
import SwiftUI
import UpdateKit

/// A menu bar app (`LSUIElement`) that gets a Dock icon only while the projects window is open
/// (docs/decisions.md, 29). The menu bar item is an `NSStatusItem` (``StatusItemController``), so its
/// menu can be built fresh for each click: the recording commands, or the recording's status and controls.
/// The screens are specified in docs/ui.md.
@main
struct CueCanApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        Window("Projects", id: "projects") {
            ProjectsView()
                .environment(delegate.app)
        }
        .defaultSize(width: 1280, height: 800)
        // CueCan opens on the recording setup, or the first-run setup; Projects follows when either is
        // closed. Not restored from the last run either, so every launch opens the same way.
        .restorationBehavior(.disabled)
        .defaultLaunchBehavior(AppModel.launchScreen == .projects ? .presented : .suppressed)
        .commands {
            EditorCommands()
            HelpCommands(app: delegate.app)
            CommandGroup(after: .newItem) {
                let command = RecordingCommand.newRecording
                Button(command.title) { command.perform(in: delegate.app) }
                    .keyboardShortcut(command.shortcut)
                    .disabled(delegate.app.betaHasEnded)
                Button("Open last project") { delegate.app.openLastProject() }
                    .keyboardShortcut("z", modifiers: [.option, .command])
                // A copy of the open take with its own edit, over the same recordings (docs/decisions.md, 77).
                Button("Duplicate") { if let url = delegate.app.openProject { delegate.app.duplicate(url) } }
                    .keyboardShortcut("d", modifiers: .command)
                    .disabled(delegate.app.openProject == nil || delegate.app.betaHasEnded)
            }
            CommandGroup(after: .windowArrangement) {
                Button("Background Tasks") { delegate.app.showBackgroundTasks() }
                    .keyboardShortcut("9", modifiers: .command)
                // Also ⌃⌥⌘P from any app, and in the menu bar menu while setting up or recording.
                Button("Show or Hide Recording Panel") { delegate.app.recorder.panel.toggleShown() }
                    .keyboardShortcut("p", modifiers: [.control, .option, .command])
            }
        }

        // First run: access, then connecting an agent (docs/ui.md, board 11). Settings opens it again.
        Window("Set Up CueCan", id: "setup") {
            AccessSetupView()
                .environment(delegate.app)
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
        .defaultPosition(.center)
        .restorationBehavior(.disabled)
        .defaultLaunchBehavior(AppModel.launchScreen == .accessSetup ? .presented : .suppressed)

        Settings {
            SettingsView()
                .environment(delegate.app)
        }
    }
}

/// Owns what lives outside SwiftUI's scenes: the menu bar item, the global shortcuts and the Dock icon.
final class AppDelegate: NSObject, NSApplicationDelegate {
    let app = AppModel()
    private var statusItem: StatusItemController?
    private var hotKeys: GlobalHotKeys?

    func applicationDidFinishLaunching(_ notification: Notification) {
        logLaunch()
        app.updater.onEvent = { line, isFailure in
            if isFailure { AppLog.shared.warning(.updates, line) } else { AppLog.shared.info(.updates, line) }
        }
        statusItem = StatusItemController(app: app)
        hotKeys = GlobalHotKeys(app: app)
        // A turn later, once the menu bar item and its window actions are in place. Not while the app is
        // only hosting its unit tests: the setup turns the camera and microphone on, and a test run would
        // ask for access to them.
        if AppModel.launchScreen == .recordingSetup, !Self.isHostingTests {
            Task { @MainActor [app] in app.recorder.openSetup() }
        }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        app.refreshBetaExpiry()
    }

    func applicationWillTerminate(_ notification: Notification) {
        AppLog.shared.quit()
    }

    /// One line per run: the version, the system, and what access macOS reports, which is the first thing
    /// to know about a recording that didn't work. Before it, whether the last run ever quit.
    private func logLaunch() {
        let log = AppLog.shared
        if AppLog.lastRunEndedUnexpectedly(in: log.recentLines(limit: 5000)) {
            log.warning(.app, "the last run ended without quitting")
        }
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "unknown"
        let build = info?["CFBundleVersion"] as? String ?? "unknown"
        let access = AccessKind.allCases.map { "\($0.rawValue)=\(SystemAccess.status(of: $0))" }.joined(separator: ", ")
        let channel = BuildChannel.isOfficial ? "official" : "source"
        log.launched("CueCan \(version) (\(build)) [\(channel)], macOS \(ProcessInfo.processInfo.operatingSystemVersionString), \(access), displays=\(NSScreen.screens.count)")
    }

    /// Xcode sets this in an app it launches to run a test bundle inside.
    private static var isHostingTests: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    }

    /// Clicking the Dock icon with no window open reopens Projects (docs/decisions.md, 29).
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows { app.showProjects() }
        return true
    }

    /// Closing the last window leaves CueCan running in the menu bar.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}
