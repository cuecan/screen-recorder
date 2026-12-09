// Copyright (c) 2026 Jelled Media, LLC.
// Source-available (CueCan Source-Available License, see LICENSE): not open source; no reuse in other products.

import AppKit
import ProjectKit
import SwiftUI

/// The Help menu: what a person needs to report a problem.
///
/// Nothing here sends anything. The report goes to the clipboard, for the person to read and paste.
struct HelpCommands: Commands {
    let app: AppModel

    var body: some Commands {
        CommandGroup(replacing: .help) {
            Button("Copy Diagnostics") { Task { await Diagnostics.copy(for: app.openProject) } }
            Button("Show Log in Finder") { Diagnostics.showLog() }
            Divider()
            Button("Report a Problem") { NSWorkspace.shared.open(Diagnostics.issues) }
        }
    }
}

/// The report and the log behind the Help menu.
enum Diagnostics {
    /// Where a problem is reported. Opening it is the person's own visit in their browser.
    static let issues = URL(string: "https://github.com/cuecan/screen-recorder/issues/new/choose") ?? URL(filePath: "/")

    /// Puts the report on the clipboard. It's the helper's report, so the speech models are in it:
    /// the app can't ask about them itself.
    static func copy(for project: URL?) async {
        let alert = NSAlert()
        do {
            let arguments = ["diagnose"] + (project.map { [$0.path(percentEncoded: false)] } ?? [])
            let output = try await CommandRunner.run(executable: ProcessingCenter.cli, arguments: arguments)
            let report = output.standardOutput.trimmingCharacters(in: .whitespacesAndNewlines)
            guard output.status == 0, !report.isEmpty else {
                throw CocoaError(.fileReadUnknown, userInfo: [NSLocalizedDescriptionKey: output.standardError.trimmingCharacters(in: .whitespacesAndNewlines)])
            }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(report, forType: .string)
            alert.messageText = "Diagnostics copied"
            alert.informativeText = "Paste them into your report."
        } catch {
            AppLog.shared.error(.app, "couldn't copy diagnostics: \(error.localizedDescription)")
            alert.alertStyle = .warning
            alert.messageText = "Couldn't copy diagnostics"
            alert.informativeText = error.localizedDescription
        }
        NSApp.activate()
        alert.runModal()
    }

    /// Shows the log file, or its folder when nothing has been logged yet.
    static func showLog() {
        let folder = AppLog.defaultDirectory
        if let log = AppLog.shared.activeFileURL, FileManager.default.fileExists(atPath: log.path(percentEncoded: false)) {
            NSWorkspace.shared.activateFileViewerSelecting([log])
        } else {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            NSWorkspace.shared.open(folder)
        }
    }
}
