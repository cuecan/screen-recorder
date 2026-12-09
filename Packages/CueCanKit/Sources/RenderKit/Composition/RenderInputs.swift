// Copyright (c) 2026 Jelled Media, LLC.
// Source-available (CueCan Source-Available License, see LICENSE): not open source; no reuse in other products.

import Foundation
import ProjectKit

/// A smoothed cut's seam, ready to play: its file, and the cut it was made for, so a seam is only ever played
/// at that cut (docs/decisions.md, 102).
public struct SmoothJoinBridge: Codable, Equatable, Sendable {
    public let file: URL
    /// Which seam mode made this bridge.
    public let seam: SmoothJoinSeam
    /// Where the seam's file plays, relative to the cut (`start < 0 < end`): the regenerated span plus half a
    /// crossfade each side.
    public let bridgeRange: TimeRange
    /// The clip before the cut, and where the voice either side of it plays, in each clip's source time.
    public let outgoing: ClipID
    public let outgoingEnd: TimeInterval
    public let incomingStart: TimeInterval

    public init(file: URL, seam: SmoothJoinSeam, bridgeRange: TimeRange? = nil, outgoing: ClipID, outgoingEnd: TimeInterval, incomingStart: TimeInterval) {
        self.file = file
        self.seam = seam
        self.bridgeRange = bridgeRange ?? seam.bridgeRange
        self.outgoing = outgoing
        self.outgoingEnd = outgoingEnd
        self.incomingStart = incomingStart
    }

    /// How far into the clip before the cut the voice gives way to the seam: up to the end of the left crossfade.
    public var outgoingInset: TimeInterval { max(0, -bridgeRange.start - SmoothJoinPlan.crossfade) }
    /// How far into the clip after the cut the voice starts again: at the start of the right crossfade.
    public var incomingInset: TimeInterval { max(0, bridgeRange.end - SmoothJoinPlan.crossfade) }

    /// Whether this seam was made for the cut between these two clips as they play now, in this mode.
    public func fits(outgoing previous: Clip, incoming clip: Clip) -> Bool {
        clip.smoothJoinSeam == seam && previous.id == outgoing && abs(previous.playedRange.end - outgoingEnd) < 1e-6 && abs(clip.playedRange.start - incomingStart) < 1e-6
    }
}

/// Immutable project inputs, including resolved primary audio, captured under the folder lock.
/// A later processing pass cannot change which audio an in-flight preview or export uses.
public struct RenderInputs: Sendable, Codable {
    public let folder: ProjectFolder
    public let project: Project
    public let edit: Edit
    public let transcripts: TranscriptIndex
    public let spellings: [SourceID: VocabularySpellings]
    public let primaryAudio: [SourceID: URL]
    /// Each source's measured levels, where they've been measured, for captions that start words on their
    /// sound (docs/decisions.md, 80).
    public let levels: [SourceID: SourceLevels]
    /// The seams of smoothed cuts that have been made for this edit and this audio, by the clip each cut leads
    /// into. A smoothed cut without one plays plain until its seam is made.
    public let smoothJoinBridges: [ClipID: SmoothJoinBridge]

    init(folder: ProjectFolder, project: Project, edit: Edit, transcripts: TranscriptIndex,
         spellings: [SourceID: VocabularySpellings], primaryAudio: [SourceID: URL], levels: [SourceID: SourceLevels] = [:],
         smoothJoinBridges: [ClipID: SmoothJoinBridge] = [:]) {
        self.folder = folder
        self.project = project
        self.edit = edit
        self.transcripts = transcripts
        self.spellings = spellings
        self.primaryAudio = primaryAudio
        self.levels = levels
        self.smoothJoinBridges = smoothJoinBridges
    }

    /// The seams already made for an edit's smoothed cuts, with the model the folder's seams were made with.
    static func bridges(folder: ProjectFolder, project: Project, edit: Edit, transcripts: TranscriptIndex,
                        spellings: [SourceID: VocabularySpellings], primaryAudio: [SourceID: URL]) -> [ClipID: SmoothJoinBridge] {
        guard edit.main.contains(where: \.smoothJoin), let model = folder.smoothCutModel() else { return [:] }
        let joins = SmoothJoinPlan.joins(project: project, edit: edit, transcripts: transcripts, spellings: spellings,
                                         primaryAudio: primaryAudio, folder: folder.url, model: model).joins
        var bridges: [ClipID: SmoothJoinBridge] = [:]
        for join in joins {
            guard let file = folder.existingBridgeURL(for: join.key),
                  let index = edit.main.firstIndex(where: { $0.id == join.clip }), index > 0 else { continue }
            bridges[join.clip] = SmoothJoinBridge(file: file, seam: join.seam, bridgeRange: join.bridgeRange, outgoing: join.outgoing,
                                                  outgoingEnd: edit.main[index - 1].playedRange.end, incomingStart: edit.main[index].playedRange.start)
        }
        return bridges
    }

    /// The same inputs with other files for the voice and the seams, such as an export's retained copies.
    func withFiles(primaryAudio: [SourceID: URL], smoothJoinBridges: [ClipID: SmoothJoinBridge]) -> RenderInputs {
        RenderInputs(folder: folder, project: project, edit: edit, transcripts: transcripts, spellings: spellings,
                     primaryAudio: primaryAudio, levels: levels, smoothJoinBridges: smoothJoinBridges)
    }

    /// Reads everything a render needs. Each mic plays its voice cleaned with its current settings, or the raw
    /// recording until that's made. With `keepingEarlierCleaning`, as the editor's preview loads, a mic being
    /// cleaned again keeps its last cleaned voice instead, so the sound doesn't drop to the raw recording and
    /// back (docs/decisions.md, 71).
    public static func load(_ folder: ProjectFolder, keepingEarlierCleaning: Bool = false) throws -> RenderInputs {
        try folder.withLock {
            let project = try folder.loadProject()
            let edit = try folder.loadEdit()
            var spellings: [SourceID: VocabularySpellings] = [:]
            var levels: [SourceID: SourceLevels] = [:]
            for source in project.sources {
                spellings[source.id] = try folder.currentSpellings(for: source.id, terms: project.vocabulary)
                if let track = source.primaryAudioTrack {
                    levels[source.id] = folder.loadLevels(for: source.id, original: track.file)
                }
            }
            let audio = folder.primaryAudio(project: project, edit: edit, keepingEarlierCleaning: keepingEarlierCleaning)
            let transcripts = try folder.loadTranscripts(fixedBy: edit)
            let bridges = bridges(folder: folder, project: project, edit: edit, transcripts: transcripts, spellings: spellings, primaryAudio: audio)
            return RenderInputs(folder: folder, project: project, edit: edit, transcripts: transcripts,
                                spellings: spellings, primaryAudio: audio, levels: levels, smoothJoinBridges: bridges)
        }
    }

    /// The same inputs with the edit changed in memory, for previewing a change without saving it, as
    /// `preview_frames` does with a layout.
    public func withEdit(_ change: (inout Edit) throws -> Void) rethrows -> RenderInputs {
        var edit = edit
        try change(&edit)
        // A seam stays only where its cut is unchanged; the composition checks that too (``SmoothJoinBridge/fits(outgoing:incoming:)``).
        return RenderInputs(folder: folder, project: project, edit: edit, transcripts: transcripts, spellings: spellings, primaryAudio: primaryAudio,
                            levels: levels, smoothJoinBridges: smoothJoinBridges)
    }

    /// Whether these inputs make the same composition as `other`, tracks and pictures alike, and differ at
    /// most in the mix: clips' and overlays' levels, and Cleanup and Voice settings while each mic plays the
    /// same file. Then a playing preview can take the new mix without being rebuilt.
    public func differsOnlyInMix(from other: RenderInputs) -> Bool {
        func withoutMix(_ edit: Edit) -> Edit {
            var edit = edit
            edit.revision = 0
            edit.audio = AudioSettings()
            for index in edit.main.indices {
                edit.main[index].voiceLevel = 0
                edit.main[index].systemAudioLevel = 0
            }
            for index in edit.overlays.indices { edit.overlays[index].level = 0 }
            return edit
        }
        return folder.url == other.folder.url && project == other.project && primaryAudio == other.primaryAudio
            && smoothJoinBridges == other.smoothJoinBridges
            && levels == other.levels && spellings == other.spellings && transcripts.transcripts == other.transcripts.transcripts
            && withoutMix(edit) == withoutMix(other.edit)
    }

    /// Static framing changes crops, not media or timing. A playing item can take new drawing instructions
    /// in place, including while a slider is being auditioned without saving an edit.
    public func differsOnlyInFraming(from other: RenderInputs) -> Bool {
        func withoutFraming(_ edit: Edit) -> Edit {
            var edit = edit
            edit.revision = 0
            edit.camera = [:]
            for index in edit.main.indices {
                edit.main[index].screenTransform = nil
                edit.main[index].cameraTransform = nil
            }
            return edit
        }
        return folder.url == other.folder.url && project == other.project && primaryAudio == other.primaryAudio
            && smoothJoinBridges == other.smoothJoinBridges
            && levels == other.levels && spellings == other.spellings && transcripts.transcripts == other.transcripts.transcripts
            && withoutFraming(edit) == withoutFraming(other.edit)
    }

    public func srtCues(timeline: EditTimeline) -> [CaptionCue] {
        CaptionBuilder.cues(edit: edit, timeline: timeline, transcripts: transcripts, spellings: spellings)
    }

    private enum CodingKeys: String, CodingKey { case folder, project, edit, transcripts, spellings, primaryAudio, levels, smoothJoinBridges }
    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        folder = try ProjectFolder(opening: values.decode(URL.self, forKey: .folder))
        project = try values.decode(Project.self, forKey: .project)
        edit = try values.decode(Edit.self, forKey: .edit)
        spellings = try values.decode([SourceID: VocabularySpellings].self, forKey: .spellings)
        primaryAudio = try values.decode([SourceID: URL].self, forKey: .primaryAudio)
        levels = try values.decode([SourceID: SourceLevels].self, forKey: .levels)
        smoothJoinBridges = try values.decode([ClipID: SmoothJoinBridge].self, forKey: .smoothJoinBridges)
        // The levels go back into the index, so words cut and overlays place as they did before encoding.
        transcripts = TranscriptIndex(try values.decode([Transcript].self, forKey: .transcripts), envelopes: levels.mapValues(\.envelope))
    }
    public func encode(to encoder: any Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(folder.url, forKey: .folder)
        try values.encode(project, forKey: .project)
        try values.encode(edit, forKey: .edit)
        try values.encode(transcripts.transcripts.values.sorted { $0.source < $1.source }, forKey: .transcripts)
        try values.encode(spellings, forKey: .spellings)
        try values.encode(primaryAudio, forKey: .primaryAudio)
        try values.encode(levels, forKey: .levels)
        try values.encode(smoothJoinBridges, forKey: .smoothJoinBridges)
    }
}
