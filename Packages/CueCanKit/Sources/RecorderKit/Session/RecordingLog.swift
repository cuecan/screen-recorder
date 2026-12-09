// Copyright (c) 2026 Jelled Media, LLC.
// Source-available (CueCan Source-Available License, see LICENSE): not open source; no reuse in other products.

import CoreGraphics
import Foundation
import ProjectKit

/// The lines a take writes to the log: what was recorded, with which devices, and what was lost on the way.
public enum RecordingLog {
    /// What a take is about to record. A part that's nil isn't being recorded, or isn't known.
    public struct Setup: Sendable, Equatable {
        public var shape: String?
        public var camera: String?
        public var cameraSize: CGSize?
        public var cameraRate: Int?
        public var microphone: String?
        public var systemAudio: Bool
        public var displaySize: CGSize?
        public var displayScale: Double?
        public var area: CGSize?
        public var freeBytes: Int64?

        public init(shape: String? = nil, camera: String? = nil, cameraSize: CGSize? = nil, cameraRate: Int? = nil,
                    microphone: String? = nil, systemAudio: Bool = false, displaySize: CGSize? = nil,
                    displayScale: Double? = nil, area: CGSize? = nil, freeBytes: Int64? = nil) {
            self.shape = shape
            self.camera = camera
            self.cameraSize = cameraSize
            self.cameraRate = cameraRate
            self.microphone = microphone
            self.systemAudio = systemAudio
            self.displaySize = displaySize
            self.displayScale = displayScale
            self.area = area
            self.freeBytes = freeBytes
        }
    }

    /// The line written as a take starts.
    public static func starting(_ setup: Setup) -> String {
        var parts: [String] = []
        if let shape = setup.shape { parts.append("shape=\(shape)") }
        if let area = setup.area {
            var screen = "screen=\(size(area)) pt"
            if let display = setup.displaySize { screen += " of \(size(display))" }
            if let scale = setup.displayScale { screen += " @\(number(scale))x" }
            parts.append(screen)
        } else {
            parts.append("screen=off")
        }
        if let camera = setup.camera {
            var line = "camera=\(camera)"
            if let picture = setup.cameraSize { line += " \(size(picture))" }
            if let rate = setup.cameraRate { line += " \(rate) fps" }
            parts.append(line)
        } else {
            parts.append("camera=off")
        }
        parts.append("mic=\(setup.microphone ?? "off")")
        parts.append("systemAudio=\(setup.systemAudio ? "on" : "off")")
        if let free = setup.freeBytes { parts.append("free=\(number(Double(free) / 1_000_000_000)) GB") }
        return "take starting: " + parts.joined(separator: ", ")
    }

    /// Buffers a take lost, per track, as `name=[screen:3,camera:1]`. Nil when it lost none.
    public static func counts(_ name: String, _ counts: [SourceTrack.Kind: Int]) -> String? {
        let lost = counts.filter { $0.value > 0 }.sorted { $0.key.rawValue < $1.key.rawValue }
        guard !lost.isEmpty else { return nil }
        return "\(name)=[" + lost.map { "\($0.key.rawValue):\($0.value)" }.joined(separator: ",") + "]"
    }

    /// The space left on the volume a take is saved to, as macOS counts it for a file a person asked for.
    public static func freeBytes(at url: URL) -> Int64? {
        try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage
    }

    private static func size(_ size: CGSize) -> String {
        "\(Int(size.width.rounded()))x\(Int(size.height.rounded()))"
    }

    private static func number(_ value: Double) -> String {
        let rounded = (value * 10).rounded() / 10
        return rounded == rounded.rounded() ? String(Int(rounded)) : String(rounded)
    }
}
