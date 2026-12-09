// Copyright (c) 2026 Jelled Media, LLC.
// Source-available (CueCan Source-Available License, see LICENSE): not open source; no reuse in other products.

import Foundation

/// What the scroll wheel does over the timeline, decided apart from the window so it can be tested:
/// Option or Control zooms, and Command moves the timeline sideways, as a wheel that clicks does with no
/// key at all. A trackpad's plain scroll is left to the scroll view.
public struct TimelineScrollRouting: Sendable {
    /// The keys held with the scroll.
    public struct Keys: OptionSet, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let command = Keys(rawValue: 1)
        public static let option = Keys(rawValue: 2)
        public static let control = Keys(rawValue: 4)
        public static let shift = Keys(rawValue: 8)
    }

    public enum Action: Equatable, Sendable {
        /// Not the timeline's: the scroll view scrolls with it as usual.
        case pass
        /// Taken and dropped, so it does nothing.
        case swallow
        /// Zoom by this many points; positive zooms in.
        case zoom(Double)
        /// Move sideways by this many points; positive moves towards the start.
        case pan(Double)
    }

    /// One turn of the wheel or move of the fingers.
    public struct Event: Sendable {
        public var keys: Keys
        public var deltaX: Double
        public var deltaY: Double
        /// A trackpad or a smooth wheel, which reports points. A wheel that clicks reports lines.
        public var isPrecise: Bool
        /// The coasting after the fingers lift.
        public var isMomentum: Bool
        /// The coasting's last event.
        public var endsMomentum: Bool

        public init(keys: Keys, deltaX: Double = 0, deltaY: Double = 0, isPrecise: Bool = true,
                    isMomentum: Bool = false, endsMomentum: Bool = false) {
            self.keys = keys
            self.deltaX = deltaX
            self.deltaY = deltaY
            self.isPrecise = isPrecise
            self.isMomentum = isMomentum
            self.endsMomentum = endsMomentum
        }
    }

    /// Points for one line of a wheel that clicks, when zooming and when moving sideways. Both are
    /// choices by feel (AUTHOR'S TAKE NEEDED).
    public static let zoomPointsPerLine = 8.0
    public static let panPointsPerLine = 40.0

    /// The last scroll the fingers made was a zoom or a sideways move, so the coasting after it is dropped.
    private var ownsMomentum = false

    public init() {}

    /// Coasting never starts a zoom or a move: after a plain scroll it stays a scroll whatever key is
    /// pressed meanwhile, and after a zoom or a move it's dropped, so neither overshoots nor turns into a
    /// scroll when the key is let go. The keys have to be the one key alone, which leaves every other
    /// combination to the scroll view.
    public mutating func route(_ event: Event) -> Action {
        if event.isMomentum {
            guard ownsMomentum else { return .pass }
            if event.endsMomentum { ownsMomentum = false }
            return .swallow
        }
        switch event.keys {
        case [.option], [.control]:
            ownsMomentum = true
            let points = event.deltaY * (event.isPrecise ? 1 : Self.zoomPointsPerLine)
            return points == 0 ? .swallow : .zoom(points)
        case [.command]:
            ownsMomentum = true
            // A trackpad or a wheel that tilts may already be scrolling sideways: the larger turn moves it.
            let delta = abs(event.deltaX) > abs(event.deltaY) ? event.deltaX : event.deltaY
            let points = delta * (event.isPrecise ? 1 : Self.panPointsPerLine)
            return points == 0 ? .swallow : .pan(points)
        case [] where !event.isPrecise && event.deltaX == 0 && event.deltaY != 0:
            // A wheel that clicks only turns up and down, and the timeline only scrolls sideways: without
            // this the wheel would do nothing here.
            ownsMomentum = false
            return .pan(event.deltaY * Self.panPointsPerLine)
        default:
            ownsMomentum = false
            return .pass
        }
    }
}

/// Where the timeline has been asked to scroll to, while the scroll view catches up.
///
/// A scroll view reports its new offset a frame or more after it's asked to move. Several turns of the
/// wheel can arrive in that time, and each has to start from where the last one asked to be, not from the
/// offset last reported, or all but the last are lost.
public struct TimelineScrollTracking: Sendable {
    /// How long a request stands in for the reported offset, in seconds: long enough for the scroll view
    /// to catch up, short enough that a later scroll made some other way isn't overridden.
    public static let window: TimeInterval = 0.25

    private var requested: (offset: Double, at: TimeInterval)?

    public init() {}

    /// The offset to start from: the last one asked for if that was just now, otherwise the reported one.
    public func base(reported: Double, at time: TimeInterval) -> Double {
        guard let requested, time >= requested.at, time - requested.at < Self.window else { return reported }
        return requested.offset
    }

    public mutating func request(_ offset: Double, at time: TimeInterval) {
        requested = (offset, time)
    }

    /// The person scrolled some other way, so the last request no longer says where the timeline is.
    public mutating func forget() {
        requested = nil
    }
}
