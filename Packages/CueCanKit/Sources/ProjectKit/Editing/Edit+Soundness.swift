// Copyright (c) 2026 Jelled Media, LLC.
// Source-available (CueCan Source-Available License, see LICENSE): not open source; no reuse in other products.

import Foundation

extension Edit {
    /// Why this edit mustn't be saved, in words, or nil when it's sound.
    ///
    /// Every operation keeps the edit sound on its own. This is the one check behind them all, made where an
    /// edit is saved (``ProjectFolder/updateEdit(author:reason:_:)``), so a slip in any operation, tool or
    /// gesture is refused with a message rather than written to a project that then plays wrongly or won't
    /// open again. It never repairs anything: a quiet repair would hide the slip.
    public var problem: String? {
        for clip in main {
            guard [clip.sourceIn, clip.sourceOut, clip.startNudge, clip.endNudge].allSatisfy(\.isFinite) else {
                return "clip \(clip.id) has a time that isn't a number."
            }
            if clip.playedRange.isEmpty { return "clip \(clip.id) would play nothing." }
            if clip.playedRange.start < -Self.sliver { return "clip \(clip.id) would start before its recording does." }
        }
        for overlay in overlays {
            if case .time(_, let range) = overlay.over, range.isEmpty || !range.start.isFinite || !range.end.isFinite {
                return "overlay \(overlay.id) would sit over no time."
            }
            if case .time(_, let range) = overlay.over, range.start < -Self.sliver {
                return "overlay \(overlay.id) would start before its recording does."
            }
        }
        for freeze in freezes {
            guard freeze.range.start.isFinite, freeze.range.end.isFinite, freeze.frame.isFinite, !freeze.range.isEmpty else {
                return "freeze \(freeze.id) would hold for no time."
            }
            if freeze.range.start < -Self.sliver { return "freeze \(freeze.id) would start before its recording does." }
        }
        for marker in markers {
            guard marker.time.isFinite else { return "marker \(marker.id) has a time that isn't a number." }
            if marker.time < -Self.sliver { return "marker \(marker.id) sits before its recording starts." }
        }
        if let problem = captions.problem { return "the caption style can't be drawn. \(problem)" }
        return nil
    }
}
