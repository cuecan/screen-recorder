import Foundation
import MCP
import ProcessingKit
import ProjectKit

/// Smooths the voice across one cut, or plays it plain again (docs/decisions.md, 102).
struct SetSmoothJoinTool: EditorTool {
    let name = "set_smooth_join"
    let description = """
        Smooths the voice across the cut into a clip, from the clip before it: a 300 ms seam centred on the cut \
        is regenerated from the real voice either side and the words said there, on this Mac. The edit keeps \
        its length, so the camera stays in sync. Use it on a cut in the middle of a sentence that sounds abrupt, \
        not on every cut. Only a cut between two sounding clips at normal speed, each at least 0.4 s long, can \
        be smoothed; not the first clip, nor a clip that plays on from a split. clip_id is the clip after the \
        cut. It waits while the seam is made, a few seconds a cut, and says if the model isn't on this Mac \
        (the cut then plays plain). enabled false plays the cut plain again. Re-cutting or deleting either side \
        makes a new cut, which starts plain; nudging keeps the smoothing.
        """
    var inputSchema: Value {
        Schema.object(
            [
                "project": Schema.project,
                "clip_id": Schema.string("The clip after the cut, such as c_3, from get_edit."),
                "enabled": Schema.boolean("true to smooth the cut, false to play it plain."),
            ],
            required: ["project", "clip_id", "enabled"]
        )
    }

    func run(_ arguments: ToolArguments, context: ToolContext) async throws -> ToolOutput {
        let folder = try context.folder(arguments)
        let clipID = try arguments.clipID("clip_id")
        guard let enabled = try arguments.optionalBool("enabled") else { throw ToolError.missingArgument("enabled") }
        let (edit, _) = try context.change(folder, reason: enabled ? "Smooth the cut into \(clipID)" : "Plain cut into \(clipID)") { edit, _ in
            try edit.setSmoothJoin(enabled, for: clipID)
        }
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
            message = "The cut into \(clipID) is smoothed. Listen to it with render; set_smooth_join with enabled false undoes it."
        }
        return try EditingOutput.after(message, edit: edit, folder: folder)
    }
}
