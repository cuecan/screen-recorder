// Copyright (c) 2026 Jelled Media, LLC.
// Source-available (CueCan Source-Available License, see LICENSE): not open source; no reuse in other products.

import CoreGraphics
import Foundation
import ProjectKit

/// Where the capture area sits, in the two coordinate systems that meet here.
///
/// AppKit places windows in global coordinates from the bottom left of the main display, with y up.
/// ScreenCaptureKit crops a display capture with `sourceRect` in that display's own points, from its top
/// left, with y down.
public enum AreaGeometry {
    /// The area as `sourceRect` for a display capture, from a frame in AppKit's global coordinates.
    public static func sourceRect(for area: CGRect, onDisplay display: CGRect) -> CGRect {
        CGRect(x: area.minX - display.minX, y: display.maxY - area.maxY, width: area.width, height: area.height)
    }

    /// The area moved as little as possible to lie inside the display, with whole-point edges.
    public static func clamped(_ area: CGRect, to display: CGRect) -> CGRect {
        let width = min(area.width, display.width)
        let height = min(area.height, display.height)
        let x = min(max(area.minX, display.minX), display.maxX - width).rounded()
        let y = min(max(area.minY, display.minY), display.maxY - height).rounded()
        return CGRect(x: x, y: y, width: width, height: height)
    }

    /// An area of a size centered on a display.
    public static func centered(width: Double, height: Double, on display: CGRect) -> CGRect {
        clamped(CGRect(x: display.midX - width / 2, y: display.midY - height / 2, width: width, height: height), to: display)
    }

    /// Whether an area reaches past the desktop, over the menu bar or the Dock.
    public static func reaches(_ area: CGRect, past desktop: CGRect) -> Bool {
        !desktop.contains(area)
    }

    /// The part of the area a window can fill: windows stay on the desktop, under the menu bar.
    public static func windowFrame(in area: CGRect, desktop: CGRect) -> CGRect {
        let inside = area.intersection(desktop)
        return inside.isNull ? area : inside
    }

    /// The four strips of a display outside the area, for the dimming that sits outside it.
    public static func dimming(around area: CGRect, on display: CGRect) -> [CGRect] {
        let inside = area.intersection(display)
        guard !inside.isNull else { return [display] }
        return [
            CGRect(x: display.minX, y: inside.maxY, width: display.width, height: display.maxY - inside.maxY),
            CGRect(x: display.minX, y: display.minY, width: display.width, height: inside.minY - display.minY),
            CGRect(x: display.minX, y: inside.minY, width: inside.minX - display.minX, height: inside.height),
            CGRect(x: inside.maxX, y: inside.minY, width: display.maxX - inside.maxX, height: inside.height),
        ].filter { $0.width > 0 && $0.height > 0 }
    }

    /// Keeps an existing selection valid after the display changes size or position. The aspect ratio
    /// is preserved even when the old selection is larger than the newly available space.
    public static func refitted(_ frame: CGRect, ratio: CaptureArea.Ratio, to display: CGRect) -> CGRect? {
        guard let maximum = CaptureArea.largest(ratio, fittingWidth: display.width, height: display.height) else { return nil }
        let height = min(maximum.heightPoints, max(2, Int(frame.height)))
        let area = CaptureArea(ratio: ratio, heightPoints: height)
        let centered = CGRect(x: frame.midX - Double(area.widthPoints) / 2, y: frame.midY - Double(height) / 2,
                              width: Double(area.widthPoints), height: Double(height))
        return clamped(centered, to: display)
    }

    /// The area in a new shape, where it was and as zoomed in as it was: the same share of the largest
    /// area its shape fits, around the same middle. An area at the largest size stays at the largest.
    ///
    /// The share is of the height, as the size menu's parts are, so text comes out as much bigger than at
    /// the largest size as it did before.
    ///
    /// - Parameters:
    ///   - frame: The area before the change, in AppKit's coordinates.
    ///   - old: The shape it had.
    ///   - desktop: The display's available desktop. An area inside it stays inside it; one pulled over
    ///     the menu bar or the Dock is fitted to the whole display.
    /// - Returns: Nil when no area of the new shape fits.
    public static func reshaped(_ frame: CGRect, from old: CaptureArea.Ratio, to ratio: CaptureArea.Ratio,
                                desktop: CGRect, display: CGRect) -> CGRect? {
        let bounds = reaches(frame, past: desktop) ? display : desktop
        guard let largest = CaptureArea.largest(ratio, fittingWidth: bounds.width, height: bounds.height) else { return nil }
        var height = largest.heightPoints
        if let oldLargest = CaptureArea.largest(old, fittingWidth: bounds.width, height: bounds.height),
           Int(frame.height) < oldLargest.heightPoints {
            let share = frame.height / Double(oldLargest.heightPoints)
            // An even height, like every area's, and never smaller than one that can be dragged to.
            let scaled = Int((Double(largest.heightPoints) * share / 2).rounded()) * 2
            height = min(largest.heightPoints, max(scaled, Int(smallestHeight), 2))
        }
        let area = CaptureArea(ratio: ratio, heightPoints: height)
        let size = CGSize(width: Double(area.widthPoints), height: Double(area.heightPoints))
        return clamped(CGRect(x: frame.midX - size.width / 2, y: frame.midY - size.height / 2, width: size.width, height: size.height),
                       to: bounds)
    }

    /// A corner dragged to resize an area while keeping its opposite corner fixed.
    public enum Corner: CaseIterable, Sendable {
        case bottomLeft, bottomRight, topLeft, topRight

        public var isLeft: Bool { self == .bottomLeft || self == .topLeft }
        public var isBottom: Bool { self == .bottomLeft || self == .bottomRight }
    }

}
