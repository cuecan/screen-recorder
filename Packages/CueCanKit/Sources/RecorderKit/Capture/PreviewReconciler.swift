// Copyright (c) 2026 Jelled Media, LLC.
// Source-available (CueCan Source-Available License, see LICENSE): not open source; no reuse in other products.

import CoreGraphics
import Foundation

/// What the Full panel's preview stream should show: a crop of one display.
public struct PreviewTarget: Sendable, Equatable {
    public var displayID: CGDirectDisplayID
    /// The crop in the display's own points, from its top left.
    public var sourceRect: CGRect
    /// How many pixels its longer side has (``AreaPreview/longestSide(showing:area:scale:)``).
    public var pixels: Double

    public init(displayID: CGDirectDisplayID, sourceRect: CGRect, pixels: Double = AreaPreview.minimumPixels) {
        self.displayID = displayID
        self.sourceRect = sourceRect
        self.pixels = pixels
    }
}

/// Brings ``AreaPreview`` to the crop that's wanted, one step at a time, remembering only what was really
/// applied. A failed step leaves the applied crop as it was, so asking for the same crop again retries it.
public struct PreviewReconciler: Sendable, Equatable {
    /// The next thing to do to the stream.
    public enum Step: Sendable, Equatable {
        /// It already shows what's wanted.
        case none
        /// Start a stream, stopping any on another display first.
        case start(PreviewTarget)
        /// Move the running stream's crop on the same display.
        case update(PreviewTarget)
        /// Nothing should show it.
        case stop
    }

    /// What the running stream shows, as last confirmed. Nil when no stream runs.
    public private(set) var applied: PreviewTarget?

    public init() {}

    public func step(toward wanted: PreviewTarget?) -> Step {
        guard let wanted else { return applied == nil ? .none : .stop }
        guard let applied else { return .start(wanted) }
        if applied == wanted { return .none }
        return applied.displayID == wanted.displayID ? .update(wanted) : .start(wanted)
    }

    /// A step succeeded: the stream shows `target` now, or nothing.
    public mutating func didApply(_ target: PreviewTarget?) {
        applied = target
    }
}
