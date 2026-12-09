// Copyright (c) 2026 Jelled Media, LLC.
// Source-available (CueCan Source-Available License, see LICENSE): not open source; no reuse in other products.

import Foundation
import ProjectKit

/// Retains the cleaned audio and smoothed cuts' seams captured by a waiting export. Processing may remove superseded cleanup
/// files; hard links on the project's volume preserve their bytes without copying a recording.
/// The owner releases these links after completion or cancellation, including queued cancellation.
public struct ExportAudioSnapshot: Sendable {
    public let inputs: RenderInputs
    private let directory: URL?

    public static func capture(_ inputs: RenderInputs) throws -> Self {
        let audioFolder = inputs.folder.url(for: .audio)
        let cleaned = inputs.primaryAudio.filter {
            $0.value.deletingLastPathComponent().standardizedFileURL.pathComponents == audioFolder.standardizedFileURL.pathComponents
        }
        // The seams of smoothed cuts are kept the same way: a later pass may remove one this export plays.
        let bridges = inputs.smoothJoinBridges
        guard !cleaned.isEmpty || !bridges.isEmpty else { return Self(inputs: inputs, directory: nil) }
        return try inputs.folder.withLock {
            let manager = FileManager.default
            // Keep it outside audio/: changing that directory's date would rebuild a playing preview.
            let directory = inputs.folder.url.appending(path: ".export-inputs-\(UUID())", directoryHint: .isDirectory)
            do {
                try manager.createDirectory(at: directory, withIntermediateDirectories: false)
                var audio = inputs.primaryAudio
                for (source, original) in cleaned {
                    let retained = directory.appending(path: "\(source)-\(original.lastPathComponent)")
                    try manager.linkItem(at: original, to: retained)
                    audio[source] = retained
                }
                var retainedBridges = bridges
                for (clip, bridge) in bridges {
                    let retained = directory.appending(path: "bridge-\(clip)-\(bridge.file.lastPathComponent)")
                    try manager.linkItem(at: bridge.file, to: retained)
                    retainedBridges[clip] = SmoothJoinBridge(file: retained, seam: bridge.seam, bridgeRange: bridge.bridgeRange, outgoing: bridge.outgoing,
                                                             outgoingEnd: bridge.outgoingEnd, incomingStart: bridge.incomingStart)
                }
                return Self(inputs: inputs.withFiles(primaryAudio: audio, smoothJoinBridges: retainedBridges), directory: directory)
            } catch {
                try? manager.removeItem(at: directory)
                throw RenderError.exportFailed("Couldn't keep the audio for this export. Try exporting again. \(error.localizedDescription)")
            }
        }
    }

    /// Removes only this export's links. Original recordings and the current cleanup remain untouched.
    public func release() throws {
        if let directory { try FileManager.default.removeItem(at: directory) }
    }
}
