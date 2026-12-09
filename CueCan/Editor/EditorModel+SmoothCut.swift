// Copyright (c) 2026 Jelled Media, LLC.
// Source-available (CueCan Source-Available License, see LICENSE): not open source; no reuse in other products.

import Foundation
import ProjectKit

/// Smoothing a cut from the editor (docs/decisions.md, 102): the timeline's right-click, the Timeline menu and
/// the clip's audio inspector all come here. The edit is saved at once; the seam is made by the helper in the
/// background, and the preview plays it once it's there.
extension EditorModel {
    /// The name the editor gives the feature, in every place it's offered.
    static let smoothCutTitle = "Smooth cut"

    /// Why the cut into a clip can't be smoothed with a seam this long, in a creator's words, or nil when it
    /// can. Without a seam, the clip's own, or the standard one.
    func smoothCutProblem(for clip: ClipID, seam: SmoothJoinSeam? = nil) -> String? {
        guard let edit else { return "The edit isn't open." }
        do {
            guard let problem = try edit.smoothJoinProblem(for: clip, seam: seam) else { return nil }
            return switch problem {
            case .firstClip: "There's no cut before the first clip."
            case .startsAtSplit: "A split isn't a cut, so there's nothing to smooth."
            case .muted: "One side of this cut is muted."
            case .spedUp: "One side of this cut is sped up."
            case .tooShort(let seam): "A clip either side is too short for a \(seam.label) seam."
            }
        } catch {
            return error.localizedDescription
        }
    }

    /// The clip whose cut is at a timeline time, within `tolerance` seconds: the clip after the cut.
    func cut(near time: TimeInterval, tolerance: TimeInterval) -> ClipID? {
        guard let timeline else { return nil }
        let joins = timeline.clips.dropFirst().filter { abs($0.timeline.start - time) <= tolerance }
        return joins.min { abs($0.timeline.start - time) < abs($1.timeline.start - time) }?.clip.id
    }

    /// The cut the Timeline menu acts on: the one at the playhead, or else the one into the selected clip.
    var cutForCommand: ClipID? {
        if let atPlayhead = cut(near: currentTime, tolerance: frameDuration) { return atPlayhead }
        guard let clip = selectedClip, edit?.main.first?.id != clip.id else { return nil }
        return clip.id
    }

    /// Whether the cut into a clip is smoothed.
    func isSmoothed(_ clip: ClipID) -> Bool {
        edit?.main.first { $0.id == clip }?.smoothJoin ?? false
    }

    /// Has the helper make the seams of smoothed cuts that play plain for want of one, once for each edit
    /// revision. Any change that moves a smoothed cut gives it a new seam to make: a nudge or a drag, an undo,
    /// a fixed word, or one of Claude's changes. Cuts that can't be smoothed as they are wait for a change.
    func requestMissingSmoothCuts() {
        guard let edit, smoothCutsRequestedAt != edit.revision else { return }
        let missing = edit.main.contains { clip in
            clip.smoothJoin && !smoothCutsReady.contains(clip.id) && (try? edit.smoothJoinProblem(for: clip.id)) == .some(nil)
        }
        guard missing, let processing else { return }
        smoothCutsRequestedAt = edit.revision
        processing.process(folder)
    }

    /// Changes the seam's length on these smoothed cuts, as one change, and has the helper make the new seams.
    /// Cuts too short for it keep the length they have.
    func setSmoothCutSeam(_ seam: SmoothJoinSeam, for clips: Set<ClipID>) {
        let targets = clips.filter { clip in
            edit?.main.first { $0.id == clip }?.smoothJoinSeam.map { $0 != seam } == true && smoothCutProblem(for: clip, seam: seam) == nil
        }
        guard !targets.isEmpty else { return }
        change("Smooth cut \(seam.label)") { edit, _ in
            for clip in targets { try edit.setSmoothJoin(seam, for: clip) }
        }
    }

    /// Smooths the cuts into these clips, or plays them plain, as one change, and has the helper make any
    /// seams that are missing. Clips whose cut can't be smoothed are left as they are.
    func setSmoothCut(_ enabled: Bool, for clips: Set<ClipID>, processing: ProcessingCenter?) {
        let targets = clips.filter { !enabled || smoothCutProblem(for: $0) == nil }
        guard !targets.isEmpty else { return }
        let changed = change(enabled ? Self.smoothCutTitle : "Plain cut") { edit, _ in
            for clip in targets { try edit.setSmoothJoin(enabled, for: clip) }
        }
        // Turning one off needs no seam, but the pass also removes the one it no longer plays.
        if changed { processing?.process(folder) }
    }
}
