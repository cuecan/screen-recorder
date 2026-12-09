// Copyright (c) 2026 Jelled Media, LLC.
// Source-available (CueCan Source-Available License, see LICENSE): not open source; no reuse in other products.

import Foundation

/// The voice a main-track clip plays: which source's track, and which stretch of that source's time.
///
/// The composition and the smoothed cuts both ask here, so a seam is made from exactly the voice that plays.
public struct ClipVoice: Equatable, Sendable {
    /// The source whose track sounds: the clip's own, or the one its audio choice names (``ClipAudio``).
    public let source: Source
    public let track: SourceTrack
    /// What the clip plays, in `source`'s time.
    public let range: TimeRange

    /// Whether the track is its source's main audio, so its cleaned voice plays in its place.
    public var isPrimary: Bool { source.primaryAudioTrack == track }

    /// The file that sounds: the cleaned voice when `primaryAudio` has one for this source and the track is
    /// its main audio, otherwise the track's own file.
    public func file(primaryAudio: [SourceID: URL], folder: URL) -> URL {
        (isPrimary ? primaryAudio[source.id] : nil) ?? track.file.url(relativeTo: folder)
    }

    /// The stretch of the file that plays `range`, in seconds from the file's start. A cleaned voice keeps
    /// its track's timing, so it's the same for both.
    public var fileRange: TimeRange {
        TimeRange(start: range.start - track.startOffset, end: range.end - track.startOffset)
    }
}

extension Project {
    /// The source and track a clip's sound comes from: the one its audio choice names, or its source's own
    /// main audio. Nil when there's none, or the choice names a track that isn't there.
    public func audioTrack(for clip: Clip) -> (source: Source, track: SourceTrack)? {
        if let choice = clip.audio {
            guard let other = source(choice.source), let track = other.track(choice.track) else { return nil }
            return (other, track)
        }
        guard let own = source(clip.source), let track = own.primaryAudioTrack else { return nil }
        return (own, track)
    }

    /// The voice a clip plays, or nil when it has no audio, or its audio's source isn't lined up with its own.
    /// It doesn't look at whether the clip is muted.
    public func voice(of clip: Clip, clock: SourceClock) -> ClipVoice? {
        guard let (audioSource, track) = audioTrack(for: clip) else { return nil }
        let played = clip.playedRange
        guard let start = clock.time(played.start, in: clip.source, as: audioSource.id) else { return nil }
        return ClipVoice(source: audioSource, track: track, range: TimeRange(start: start, end: start + played.duration))
    }
}
