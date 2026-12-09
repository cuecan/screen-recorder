// Copyright (c) 2026 Jelled Media, LLC.
// Source-available (CueCan Source-Available License, see LICENSE): not open source; no reuse in other products.

import AppKit
import ProjectKit
import SwiftUI

/// Gives the scroll wheel and the trackpad more to do over the view it sits behind
/// (``TimelineScrollRouting``): Option or Control with the wheel zooms, Command with it moves the view
/// sideways, as a wheel that clicks does on its own, and a pinch zooms. The scroll view in front would take
/// the wheel as plain scrolling and ignore the pinch, so they're taken before it sees them.
struct ScrollZoomCatcher: NSViewRepresentable {
    /// The points to zoom by, the pointer's distance from the view's leading edge, and the event's time.
    let zoom: (_ points: Double, _ x: Double, _ time: TimeInterval) -> Void
    /// The points to move sideways by, positive towards the start, and the event's time.
    let pan: (_ points: Double, _ time: TimeInterval) -> Void

    func makeNSView(context: Context) -> Catcher { Catcher() }
    /// A step of a pinch, as the share to zoom by, with the pointer's distance and the event's time.
    let magnify: (_ magnification: Double, _ x: Double, _ time: TimeInterval) -> Void

    func updateNSView(_ view: Catcher, context: Context) {
        view.zoom = zoom
        view.magnify = magnify
        view.pan = pan
    }
    static func dismantleNSView(_ view: Catcher, coordinator: ()) { view.stop() }

    final class Catcher: NSView {
        var zoom: ((Double, Double, TimeInterval) -> Void)?
        var pan: ((Double, TimeInterval) -> Void)?
        var magnify: ((Double, Double, TimeInterval) -> Void)?
        private var monitor: Any?
        private var routing = TimelineScrollRouting()

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel, .magnify]) { [weak self] event in
                guard let self, self.takes(event) else { return event }
                return nil
            }
        }

        func stop() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }

        /// Whether the event was the timeline's, which it then acts on. Nothing is taken behind a sheet or
        /// a modal window, or while the view is hidden.
        private func takes(_ event: NSEvent) -> Bool {
            guard let window, event.window === window, window.attachedSheet == nil, NSApp.modalWindow == nil,
                  !isHiddenOrHasHiddenAncestor else { return false }
            let point = convert(event.locationInWindow, from: nil)
            guard bounds.contains(point) else { return false }
            if event.type == .magnify {
                if event.magnification != 0 { magnify?(event.magnification, point.x, event.timestamp) }
                return true
            }
            var keys: TimelineScrollRouting.Keys = []
            if event.modifierFlags.contains(.command) { keys.insert(.command) }
            if event.modifierFlags.contains(.option) { keys.insert(.option) }
            if event.modifierFlags.contains(.control) { keys.insert(.control) }
            if event.modifierFlags.contains(.shift) { keys.insert(.shift) }
            let action = routing.route(.init(
                keys: keys, deltaX: event.scrollingDeltaX, deltaY: event.scrollingDeltaY,
                isPrecise: event.hasPreciseScrollingDeltas, isMomentum: !event.momentumPhase.isEmpty,
                endsMomentum: !event.momentumPhase.intersection([.ended, .cancelled]).isEmpty))
            switch action {
            case .pass: return false
            case .swallow: return true
            case .zoom(let points):
                zoom?(points, point.x, event.timestamp)
                return true
            case .pan(let points):
                pan?(points, event.timestamp)
                return true
            }
        }
    }
}

/// What the timeline remembers between turns of the wheel. It isn't observed: nothing draws from it.
final class TimelineScrollState {
    var tracking = TimelineScrollTracking()
    /// The offset a zoom with the wheel worked out for the zoom it set, which the timeline moves to once
    /// the content has its new width.
    var plannedZoom: (zoom: Double, offset: Double)?
    /// The wheel moved or zoomed the timeline, so playback stops pulling it back to the playhead, as after
    /// a scroll by hand.
    var suspendsFollowing = false
}
