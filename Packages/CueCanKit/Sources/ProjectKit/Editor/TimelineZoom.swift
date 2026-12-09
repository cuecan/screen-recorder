// Copyright (c) 2026 Jelled Media, LLC.
// Source-available (CueCan Source-Available License, see LICENSE): not open source; no reuse in other products.

import Foundation

/// Timeline zoom in points per second, shared by the slider, shortcuts and fit command.
public enum TimelineZoom {
    public static let range: ClosedRange<Double> = (1.0 / 64)...512
    /// The slider uses powers of two, so it offers useful precision from a long take down to a frame.
    public static var exponentRange: ClosedRange<Double> { log2(range.lowerBound)...log2(range.upperBound) }
    /// Empty space before and after the edit, including the trailing scroll margin.
    public static let horizontalPadding = TimelineLane.leading * 2 + 40

    public static func clamped(_ value: Double) -> Double {
        guard value.isFinite else { return range.lowerBound }
        return min(range.upperBound, max(range.lowerBound, value))
    }

    /// The zoom after the scroll wheel turns with a zoom key held: each point scrolled changes it by the
    /// same share, so it feels the same zoomed in or out. Positive points zoom in. They come as the system
    /// reports them, so which way the wheel turns follows the person's scroll direction setting.
    ///
    /// How fast it zooms is a choice by feel (AUTHOR'S TAKE NEEDED).
    public static func scrolled(_ zoom: Double, by points: Double) -> Double {
        let zoom = clamped(zoom)
        guard points.isFinite else { return zoom }
        // Past the whole range either way, so the multiplication can't overflow.
        let exponent = min(max(points * 0.01, -20), 20)
        return clamped(zoom * exp(exponent))
    }

    /// The zoom after a pinch on the trackpad moves by `magnification`, the share the system reports for
    /// each step of the pinch: spreading the fingers zooms in.
    public static func magnified(_ zoom: Double, by magnification: Double) -> Double {
        let zoom = clamped(zoom)
        guard magnification.isFinite, magnification > -1 else { return zoom }
        return clamped(zoom * (1 + magnification))
    }

    /// Fits the entire edit without creating a horizontal scroller from its own trailing margin.
    public static func fitted(duration: TimeInterval, viewport: Double) -> Double {
        guard duration.isFinite, duration > 0, viewport.isFinite else { return range.lowerBound }
        return clamped((viewport - horizontalPadding) / duration)
    }
}
