// Copyright (c) 2026 Jelled Media, LLC.
// Source-available (CueCan Source-Available License, see LICENSE): not open source; no reuse in other products.

import Foundation

/// `edit.json`: the cut, as a timeline of clips over the project's sources.
///
/// The main track is the person talking, in playback order. Overlays sit over ranges of the main track's
/// words, or of its source time, so they follow every cut, and so do freezes. The look, fixes to the transcript, audio
/// and camera framing are settings for the whole edit. Every change
/// goes through ``ProjectFolder/updateEdit(author:reason:_:)``, which snapshots the previous version into
/// `history/` first.
public struct Edit: Codable, Equatable, Sendable {
    /// The format version of `edit.json`. Bump it on any incompatible change.
    public static let currentFormatVersion = 15

    public var formatVersion: Int
    /// Goes up by one on every saved change. The app watches it to know when to rebuild the preview.
    public var revision: Int
    /// The next number for a clip, overlay, freeze or marker id.
    public var nextClipNumber: Int
    /// The main track, in playback order.
    public var main: [Clip]
    /// Pictures and clips on top of the main track, back to front (docs/decisions.md, 54).
    public var overlays: [Overlay]
    /// Where the picture holds on one frame (docs/decisions.md, 59).
    public var freezes: [Freeze]
    /// Source-time markers (M in the editor), which follow cuts and are covered by Undo.
    public var markers: [Marker]
    /// Fixes to the transcript, laid over it in order: each replaces a run of words (docs/decisions.md, 69).
    public var fixes: [WordFix]
    /// What every clip shares, in both shapes: rounded corners, the background and mirroring. Each clip sets
    /// its own inset and camera side (docs/decisions.md, 61, 68 and 77).
    public var look: EditLook
    public var audio: AudioSettings
    /// Animated captions (docs/decisions.md, 80).
    public var captions: Captions
    /// How each source's camera is framed, by source and by kind of slot. A source without an entry is
    /// centred, not zoomed (docs/decisions.md, 52).
    public var camera: [SourceID: CameraFramings]

    public init(
        main: [Clip] = [],
        overlays: [Overlay] = [],
        freezes: [Freeze] = [],
        markers: [Marker] = [],
        fixes: [WordFix] = [],
        look: EditLook = EditLook(),
        audio: AudioSettings = AudioSettings(),
        captions: Captions = Captions(),
        camera: [SourceID: CameraFramings] = [:]
    ) {
        self.formatVersion = Self.currentFormatVersion
        self.revision = 0
        self.nextClipNumber = 1
        self.main = main
        self.overlays = overlays
        self.freezes = freezes
        self.markers = markers
        self.fixes = fixes
        self.look = look
        self.audio = audio
        self.captions = captions
        self.camera = camera
        self.nextClipNumber = highestNumber + 1
    }

    private enum CodingKeys: String, CodingKey {
        case formatVersion, revision, nextClipNumber, main, overlays, freezes, markers, fixes, look, audio, captions, camera
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        formatVersion = try container.decode(Int.self, forKey: .formatVersion)
        revision = try container.decode(Int.self, forKey: .revision)
        nextClipNumber = try container.decode(Int.self, forKey: .nextClipNumber)
        main = try container.decode([Clip].self, forKey: .main)
        overlays = try container.decode([Overlay].self, forKey: .overlays)
        freezes = try container.decode([Freeze].self, forKey: .freezes)
        markers = try container.decodeIfPresent([Marker].self, forKey: .markers) ?? []
        fixes = try container.decode([WordFix].self, forKey: .fixes)
        look = try container.decode(EditLook.self, forKey: .look)
        audio = try container.decode(AudioSettings.self, forKey: .audio)
        captions = try container.decodeIfPresent(Captions.self, forKey: .captions) ?? Captions()
        camera = try container.decode([SourceID: CameraFramings].self, forKey: .camera)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(formatVersion, forKey: .formatVersion)
        try container.encode(revision, forKey: .revision)
        try container.encode(nextClipNumber, forKey: .nextClipNumber)
        try container.encode(main, forKey: .main)
        try container.encode(overlays, forKey: .overlays)
        try container.encode(freezes, forKey: .freezes)
        if !markers.isEmpty { try container.encode(markers, forKey: .markers) }
        try container.encode(fixes, forKey: .fixes)
        try container.encode(look, forKey: .look)
        try container.encode(audio, forKey: .audio)
        if captions != Captions() { try container.encode(captions, forKey: .captions) }
        try container.encode(camera, forKey: .camera)
    }

    /// The look a clip is drawn with, in either shape: its own camera side over what the edit shares.
    public func look(of clip: Clip) -> OutputLook {
        OutputLook(look, clip.look)
    }

    /// The whole look as most of the edit plays it: what the edit shares, with the camera side that covers
    /// the most time, for the next take to start with. Nil with no clips.
    public var prevailingLook: OutputLook? {
        guard !main.isEmpty else { return nil }
        // Captions don't carry into the next take: they're turned on per edit (docs/decisions.md, 80).
        let looks = main.map { var look = $0.look; look.captions = false; return look }
        var time: [ClipLook: TimeInterval] = [:]
        for (clip, look) in zip(main, looks) { time[look, default: 0] += clip.duration }
        // Ties go to the earliest clip's look, so the answer doesn't depend on dictionary order.
        let most = time.values.max() ?? 0
        return OutputLook(look, looks.first { time[$0] == most } ?? ClipLook())
    }

    /// How a source's camera is framed, slot by slot.
    public func framings(for source: SourceID) -> CameraFramings {
        camera[source] ?? CameraFramings()
    }

    /// Frames one kind of slot of a source's camera, leaving the others as they are.
    public mutating func setFraming(_ framing: CameraFraming, slot: CameraSlot, for source: SourceID) {
        var framings = framings(for: source)
        framings[slot] = framing
        camera[source] = framings
    }

    /// Replaces how a source's camera is framed. No framed slot is stored as no entry.
    public mutating func setFramings(_ framings: CameraFramings, for source: SourceID) {
        camera[source] = framings.isEmpty ? nil : framings
    }

    /// The highest number any clip, overlay, freeze or marker id uses. They share one counter.
    private var highestNumber: Int {
        max(
            main.map(\.id.number).max() ?? 0,
            overlays.map(\.id.number).max() ?? 0,
            freezes.map(\.id.number).max() ?? 0,
            markers.map(\.id.number).max() ?? 0
        )
    }

    /// Takes the next number for a clip, overlay, freeze or marker id.
    private mutating func makeNumber() -> Int {
        nextClipNumber = max(nextClipNumber, highestNumber + 1)
        defer { nextClipNumber += 1 }
        return nextClipNumber
    }

    /// Takes the next clip id.
    public mutating func makeClipID() -> ClipID {
        ClipID(number: makeNumber())
    }

    /// Takes the next overlay id.
    public mutating func makeOverlayID() -> OverlayID {
        OverlayID(number: makeNumber())
    }

    /// Takes the next freeze id.
    public mutating func makeFreezeID() -> FreezeID {
        FreezeID(number: makeNumber())
    }

    /// Takes the next marker id.
    public mutating func makeMarkerID() -> MarkerID {
        MarkerID(number: makeNumber())
    }

    /// The edit's length: the main track's clips back to back.
    public var duration: TimeInterval {
        main.reduce(0) { $0 + $1.duration }
    }

    /// Where each main-track clip starts on the edited timeline.
    public var clipStartTimes: [TimeInterval] {
        var position: TimeInterval = 0
        return main.map { clip in
            defer { position += clip.duration }
            return position
        }
    }
}
