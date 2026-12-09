// Copyright (c) 2026 Jelled Media, LLC.
// Source-available (CueCan Source-Available License, see LICENSE): not open source; no reuse in other products.

import Foundation
import MCP
import ProcessingKit
import ProjectKit

/// Smooths the voice across one cut, or plays it plain again (docs/decisions.md, 102).
struct SetSmoothJoinTool: EditorTool {
    let name = "set_smooth_join"
    let description = """
        Smooths the voice across the cut into a clip, from the clip before it: a span across the cut—by default \
        the tight word-aligned span covering the last word before the cut and the first word after it—is \
        regenerated from the real voice either side and the words said there, on this Mac. The edit keeps its \
        length, so the camera stays in sync. Use it on a cut in the middle of a sentence that sounds abrupt, not \
        on every cut. Optional seam_ms (300 or 500) forces a fixed centred span instead of the word-aligned \
        tight span. Only a cut between two sounding clips at normal speed can be smoothed, each at least 0.4 s \
        long (0.5 s for a 500 ms seam); not the first clip, nor a clip that plays on from a split. clip_id is \
        the clip after the cut. It waits while the seam is made, a few seconds a cut, and says if the model \
        isn't on this Mac (the cut then plays plain). enabled false plays the cut plain again. Re-cutting or \
        deleting either side makes a new cut, which starts plain; nudging keeps the smoothing.
        """
    var inputSchema: Value {
        Schema.object(
            [
                "project": Schema.project,
                "clip_id": Schema.string("The clip after the cut, such as c_3, from get_edit."),
                "enabled": Schema.boolean("true to smooth the cut, false to play it plain."),
                "seam_ms": Schema.number("Optional fixed seam in ms (300 or 500). Left out, uses the default tight word-aligned span (or keeps the seam already set)."),
            ],
            required: ["project", "clip_id", "enabled"]
        )
    }

    func run(_ arguments: ToolArguments, context: ToolContext) async throws -> ToolOutput {
        let folder = try context.folder(arguments)
        let clipID = try arguments.clipID("clip_id")
        guard let enabled = try arguments.optionalBool("enabled") else { throw ToolError.missingArgument("enabled") }
        let seam = try arguments.optionalDouble("seam_ms").map { milliseconds -> SmoothJoinSeam in
            guard let seam = SmoothJoinSeam(milliseconds: milliseconds) else { throw ToolError.invalidValue("seam_ms", "use 300 or 500.") }
            return seam
        }
        if !enabled { try arguments.reject(["seam_ms"], because: "a plain cut has no seam.") }
        let (edit, _) = try context.change(folder, reason: enabled ? "Smooth the cut into \(clipID)" : "Plain cut into \(clipID)") { edit, _ in
            if let seam { try edit.setSmoothJoin(seam, for: clipID) } else { try edit.setSmoothJoin(enabled, for: clipID) }
        }
        let length = edit.main.first { $0.id == clipID }?.smoothJoinSeam?.label ?? SmoothJoinSeam.standard.label
        let report = try await SmoothJoinProcessor(helper: context.smoothCut).process(folder)
        // Turned off, the pass only removes the seam; any problem making other cuts' seams isn't this one's.
        guard enabled else { return try EditingOutput.after("The cut into \(clipID) plays plain.", edit: edit, folder: folder) }
        let message: String
        if let problem = report.modelProblem {
            message = "The cut into \(clipID) is marked smoothed, but it plays plain for now. \(problem)"
        } else if let failure = report.failures[clipID] {
            message = "The cut into \(clipID) is marked smoothed, but its seam couldn't be made, so it plays plain: \(failure)"
        } else if let skipped = report.skipped[clipID] {
            message = "The cut into \(clipID) is marked smoothed, but it plays plain: \(skipped)"
        } else {
            message = "The cut into \(clipID) is smoothed with a \(length) seam. Listen to it with render; set_smooth_join with enabled false undoes it."
        }
        return try EditingOutput.after(message, edit: edit, folder: folder)
    }
}
