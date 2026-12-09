// Copyright (c) 2026 Jelled Media, LLC.
// Source-available (CueCan Source-Available License, see LICENSE): not open source; no reuse in other products.

import Foundation

/// Why the cut into a clip can't be smoothed (docs/decisions.md, 102).
public enum SmoothJoinProblem: Codable, Equatable, Sendable {
    /// The clip is first on the main track, so no cut comes before it.
    case firstClip
    /// The clip plays on from a split, so its start isn't a cut.
    case startsAtSplit
    /// The clip or the one before it plays no sound.
    case muted
    /// The clip or the one before it is sped up.
    case spedUp
    /// The clip or the one before it is too short to hold a seam this long and the real voice it's matched
    /// to (``SmoothJoinSeam/minimumClip``).
    case tooShort(SmoothJoinSeam)
}

extension Edit {
    /// How much of each clip's voice, either side of a smoothed cut, the seam is conditioned on, in seconds.
    /// The bake-off's windows (docs/audio-cut-smoothing-bakeoff-findings.md).
    public static let smoothJoinContext: TimeInterval = 3

    /// Why the cut into a main-track clip can't be smoothed with a seam this long, or nil when it can.
    /// Without a seam, the clip's own, or else the standard one.
    public func smoothJoinProblem(for clipID: ClipID, seam: SmoothJoinSeam? = nil) throws(EditError) -> SmoothJoinProblem? {
        guard let index = main.firstIndex(where: { $0.id == clipID }) else { throw .unknownClip(clipID) }
        return smoothJoinProblem(at: index, checkingLength: true, seam: seam)
    }

    /// Why the cut into the clip at `index` can't be smoothed. A clip's length isn't checked when settling
    /// an edit, so a nudge that briefly makes a clip short doesn't take away its smoothing: the cut plays
    /// plain until it's long enough again.
    func smoothJoinProblem(at index: Int, checkingLength: Bool, seam: SmoothJoinSeam? = nil) -> SmoothJoinProblem? {
        guard index > 0, index < main.count else { return .firstClip }
        let seam = seam ?? main[index].smoothJoinSeam ?? .standard
        let clip = main[index]
        let previous = main[index - 1]
        if clip.startsAtSplit { return .startsAtSplit }
        if clip.isMuted || previous.isMuted || clip.speed.sound == .muted || previous.speed.sound == .muted { return .muted }
        if !clip.speed.isNormal || !previous.speed.isNormal { return .spedUp }
        if checkingLength, min(clip.duration, previous.duration) < seam.minimumClip { return .tooShort(seam) }
        return nil
    }

    /// Smooths the cut into a clip, from the clip before it, with a seam this long, or plays it plain
    /// again with nil.
    public mutating func setSmoothJoin(_ seam: SmoothJoinSeam?, for clipID: ClipID) throws(EditError) {
        guard let index = main.firstIndex(where: { $0.id == clipID }) else { throw .unknownClip(clipID) }
        if let seam, let problem = smoothJoinProblem(at: index, checkingLength: true, seam: seam) {
            throw .cannotSmoothJoin(clipID, problem)
        }
        main[index].smoothJoinSeam = seam
    }

    /// Smooths the cut into a clip, keeping any seam length already chosen, or plays it plain again.
    public mutating func setSmoothJoin(_ enabled: Bool, for clipID: ClipID) throws(EditError) {
        guard let clip = main.first(where: { $0.id == clipID }) else { throw .unknownClip(clipID) }
        try setSmoothJoin(enabled ? clip.smoothJoinSeam ?? .standard : nil, for: clipID)
    }

    /// Takes the smoothing off any cut that changed into a different cut, or can no longer be smoothed.
    ///
    /// A smoothed cut stays smoothed while it's the same cut: the same place in the clip before it and in
    /// this clip, where each edge was put. Nudging either edge keeps it, and its seam is made again for the
    /// new place. Deleting, moving or re-cutting either side makes a different cut, which starts plain.
    /// ``ProjectFolder/updateEdit(author:reason:_:)`` runs it on every change.
    public mutating func settleSmoothJoins(after previous: Edit) {
        let before = Dictionary(previous.main.indices.map { (previous.main[$0].id, $0) }, uniquingKeysWith: { first, _ in first })
        for index in main.indices where main[index].smoothJoin {
            if smoothJoinProblem(at: index, checkingLength: false) != nil {
                main[index].smoothJoin = false
                continue
            }
            // Turned on by this change, or by a new clip, stays; one carried over from before is checked.
            if let old = before[main[index].id], previous.main[old].smoothJoin, previous.cutIdentity(at: old) != cutIdentity(at: index) {
                main[index].smoothJoin = false
            }
        }
    }

    /// What makes a cut the same cut: both sides' sources, and where each edge was put before any nudge.
    private func cutIdentity(at index: Int) -> CutIdentity? {
        guard index > 0, index < main.count else { return nil }
        let previous = main[index - 1]
        let clip = main[index]
        return CutIdentity(outgoingSource: previous.source, outgoingEdge: previous.sourceOut,
                           incomingSource: clip.source, incomingEdge: clip.sourceIn)
    }

    private struct CutIdentity: Equatable {
        var outgoingSource: SourceID
        var outgoingEdge: TimeInterval
        var incomingSource: SourceID
        var incomingEdge: TimeInterval

        static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.outgoingSource == rhs.outgoingSource && lhs.incomingSource == rhs.incomingSource
                && abs(lhs.outgoingEdge - rhs.outgoingEdge) < Edit.sliver && abs(lhs.incomingEdge - rhs.incomingEdge) < Edit.sliver
        }
    }
}
