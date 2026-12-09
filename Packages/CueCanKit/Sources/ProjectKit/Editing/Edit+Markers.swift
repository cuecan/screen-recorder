// Copyright (c) 2026 Jelled Media, LLC.
// Source-available (CueCan Source-Available License, see LICENSE): not open source; no reuse in other products.

import Foundation

/// Source-time markers (M in the editor), stored in `edit.json` so they follow cuts and are covered by Undo.
extension Edit {
    /// Places a marker at a time on the edited timeline, anchored to the source moment playing there.
    /// Returns nil when a marker already sits within 0.01 s of that source moment.
    @discardableResult
    public mutating func addMarker(atTimeline time: TimeInterval, label: String? = nil) throws(EditError) -> Marker? {
        guard time.isFinite else { throw .timeOutsideEdit(time, duration: duration) }
        guard let placed = placement(at: time) else { throw .timeOutsideEdit(time, duration: duration) }
        let sourceTime = placed.sourceTime(at: time)
        let source = placed.clip.source
        if markers.contains(where: { $0.source == source && abs($0.time - sourceTime) < 0.01 }) {
            return nil
        }
        let marker = Marker(id: makeMarkerID(), source: source, time: sourceTime, label: label)
        markers.append(marker)
        return marker
    }

    /// Removes a marker by id.
    public mutating func removeMarker(_ id: MarkerID) throws(EditError) {
        guard markers.contains(where: { $0.id == id }) else { throw .unknownMarker(id) }
        markers.removeAll { $0.id == id }
    }

    /// The marker closest to a timeline time within `tolerance` seconds, or nil if none is near.
    public func marker(nearTimeline time: TimeInterval, tolerance: TimeInterval) -> Marker? {
        guard time.isFinite, tolerance >= 0 else { return nil }
        return markerPositions
            .filter { abs($0.time - time) <= tolerance }
            .min { abs($0.time - time) < abs($1.time - time) }?
            .marker
    }

    /// Removes a marker within `tolerance` seconds of a timeline time, or adds one there if none is near.
    /// Returns the added marker, or nil when an existing marker was removed.
    @discardableResult
    public mutating func toggleMarker(
        atTimeline time: TimeInterval,
        tolerance: TimeInterval = 0.1,
        label: String? = nil
    ) throws(EditError) -> Marker? {
        if let existing = marker(nearTimeline: time, tolerance: tolerance) {
            try removeMarker(existing.id)
            return nil
        }
        return try addMarker(atTimeline: time, label: label)
    }

    /// Every time on the edited timeline where a marker's source moment plays, in timeline order.
    public func timelineTimes(of marker: Marker) -> [TimeInterval] {
        var times: [TimeInterval] = []
        for placed in placements where placed.clip.source == marker.source {
            let played = placed.clip.playedRange
            if marker.time >= played.start - Self.sliver, marker.time <= played.end + Self.sliver {
                let clamped = min(max(marker.time, played.start), played.end)
                times.append(placed.timelineTime(ofSourceTime: clamped))
            }
        }
        return times
    }

    /// Every marker projected onto the edited timeline, sorted by timeline time.
    public var markerPositions: [(marker: Marker, time: TimeInterval)] {
        markers.flatMap { marker in timelineTimes(of: marker).map { (marker: marker, time: $0) } }
            .sorted { $0.time < $1.time }
    }
}
