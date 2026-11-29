import Foundation

/// Why the cut into a clip can't be smoothed (docs/decisions.md, 102).
public enum SmoothJoinProblem: String, Codable, Equatable, Sendable {
    /// The clip is first on the main track, so no cut comes before it.
    case firstClip
    /// The clip plays on from a split, so its start isn't a cut.
    case startsAtSplit
    /// The clip or the one before it plays no sound.
    case muted
    /// The clip or the one before it is sped up.
    case spedUp
    /// The clip or the one before it is too short to hold the seam and the real voice it's matched to.
    case tooShort
}

extension Edit {
    /// How much of each clip's voice, either side of a smoothed cut, the seam is conditioned on, in seconds.
    /// The bake-off's windows (docs/audio-cut-smoothing-bakeoff-findings.md).
    public static let smoothJoinContext: TimeInterval = 3

    /// The shortest clip either side of a smoothed cut: the half seam, its crossfade and the 200 ms of real
    /// voice the bridge is lined up and gain-matched on, with room to spare. Shorter, the cut plays plain.
    public static let smoothJoinMinimumClip: TimeInterval = 0.40

    /// Why the cut into a main-track clip can't be smoothed, or nil when it can.
    public func smoothJoinProblem(for clipID: ClipID) throws(EditError) -> SmoothJoinProblem? {
        guard let index = main.firstIndex(where: { $0.id == clipID }) else { throw .unknownClip(clipID) }
        return smoothJoinProblem(at: index, checkingLength: true)
    }

    /// Why the cut into the clip at `index` can't be smoothed. A clip's length isn't checked when settling
    /// an edit, so a nudge that briefly makes a clip short doesn't take away its smoothing: the cut plays
    /// plain until it's long enough again.
    func smoothJoinProblem(at index: Int, checkingLength: Bool) -> SmoothJoinProblem? {
        guard index > 0, index < main.count else { return .firstClip }
        let clip = main[index]
        let previous = main[index - 1]
        if clip.startsAtSplit { return .startsAtSplit }
        if clip.isMuted || previous.isMuted || clip.speed.sound == .muted || previous.speed.sound == .muted { return .muted }
        if !clip.speed.isNormal || !previous.speed.isNormal { return .spedUp }
        if checkingLength, min(clip.duration, previous.duration) < Self.smoothJoinMinimumClip { return .tooShort }
        return nil
    }

    /// Smooths the cut into a clip, from the clip before it, or plays it plain again.
    public mutating func setSmoothJoin(_ enabled: Bool, for clipID: ClipID) throws(EditError) {
        guard let index = main.firstIndex(where: { $0.id == clipID }) else { throw .unknownClip(clipID) }
        if enabled, let problem = smoothJoinProblem(at: index, checkingLength: true) {
            throw .cannotSmoothJoin(clipID, problem)
        }
        main[index].smoothJoin = enabled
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
