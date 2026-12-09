// Copyright (c) 2026 Jelled Media, LLC.
// Source-available (CueCan Source-Available License, see LICENSE): not open source; no reuse in other products.

import Foundation
import MCP
import ProjectKit
import TranscribeKit

struct GetDiagnosticsTool: EditorTool {
    let name = "get_diagnostics"
    let description = """
        Returns a diagnostic report, made on this Mac, for troubleshooting or filing a bug report: CueCan and \
        macOS versions, Apple silicon model, speech model installation status, recent log lines from \
        ~/Library/Logs/CueCan/cuecan.log, and (when project is given) the project's format versions, track health, \
        lip-sync offset and processing status — even if the project fails to open. It has no transcript text and \
        shortens the home folder to ~, but a log line or an error can name a project folder, a file or a device, \
        so ask the person to read it before they post it. It makes no network requests.
        """
    let inputSchema = Schema.object([
        "project": Schema.project,
        "log_lines": Schema.number("How many recent log lines to include, from 0 to 300. Defaults to 80."),
        "format": Schema.oneOf(["markdown", "json"], "Output format: markdown (default, ready to paste into a GitHub issue) or json."),
    ])
    let readOnly = true

    func run(_ arguments: ToolArguments, context: ToolContext) async throws -> ToolOutput {
        let logLines = try arguments.optionalInt("log_lines") ?? 80
        guard (0...300).contains(logLines) else {
            throw ToolError.invalidValue("log_lines", "must be between 0 and 300.")
        }
        let format = try arguments.optionalString("format") ?? "markdown"
        guard format == "markdown" || format == "json" else {
            throw ToolError.invalidValue("format", "expected markdown or json.")
        }

        let projectURL: URL?
        if let reference = try arguments.optionalString("project") {
            projectURL = try resolveProjectURL(reference, in: context.library)
        } else {
            projectURL = nil
        }

        let modelStatus = SpeechModels.status
        let report = DiagnosticsReport.collect(
            projectURL: projectURL,
            speechModels: .init(
                parakeet: modelStatus.parakeet,
                vocabulary: modelStatus.vocabulary,
                wordTiming: modelStatus.wordTiming
            ),
            log: context.log,
            logLines: logLines
        )

        if format == "json" {
            return try .json(report)
        }
        return ToolOutput(text: report.markdown)
    }

    /// Resolves a project reference, falling back to an existing directory path so broken or older-format
    /// projects can still be diagnosed.
    private func resolveProjectURL(_ reference: String, in library: ProjectLibrary) throws -> URL {
        if let folder = try? library.find(reference) {
            return folder.url
        }
        let expanded = (reference as NSString).expandingTildeInPath
        let direct = URL(filePath: expanded)
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: direct.path(percentEncoded: false), isDirectory: &isDir), isDir.boolValue {
            return direct
        }
        let inLibrary = library.projectsFolder.appending(path: reference)
        if FileManager.default.fileExists(atPath: inLibrary.path(percentEncoded: false), isDirectory: &isDir), isDir.boolValue {
            return inLibrary
        }
        throw ToolError.invalidValue("project", "couldn't find a project or folder at \(reference).")
    }
}
