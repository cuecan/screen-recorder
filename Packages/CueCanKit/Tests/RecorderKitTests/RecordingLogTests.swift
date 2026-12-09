// Copyright (c) 2026 Jelled Media, LLC.
// Source-available (CueCan Source-Available License, see LICENSE): not open source; no reuse in other products.

import CoreGraphics
import Foundation
import ProjectKit
import Testing
@testable import RecorderKit

@Suite struct RecordingLogTests {
    @Test func theStartLineSaysWhatIsRecordedAndWithWhat() {
        let line = RecordingLog.starting(.init(
            shape: "landscape", camera: "Studio Camera", cameraSize: CGSize(width: 1920, height: 1080), cameraRate: 60,
            microphone: "Desk Mic", systemAudio: true, displaySize: CGSize(width: 2560, height: 1440), displayScale: 2,
            area: CGSize(width: 1920, height: 1080), freeBytes: 316_400_000_000))
        #expect(line == "take starting: shape=landscape, screen=1920x1080 pt of 2560x1440 @2x, camera=Studio Camera 1920x1080 60 fps, mic=Desk Mic, systemAudio=on, free=316.4 GB")
    }

    @Test func whatIsOffSaysSo() {
        #expect(RecordingLog.starting(.init(camera: "Studio Camera")) == "take starting: screen=off, camera=Studio Camera, mic=off, systemAudio=off")
        #expect(RecordingLog.starting(.init(area: CGSize(width: 1280, height: 720), freeBytes: 2_000_000_000))
            == "take starting: screen=1280x720 pt, camera=off, mic=off, systemAudio=off, free=2 GB")
    }

    @Test func lostBuffersAreCountedPerTrackAndLeftOutWhenThereAreNone() {
        #expect(RecordingLog.counts("dropped", [.screen: 3, .camera: 1, .microphone: 0]) == "dropped=[camera:1,screen:3]")
        #expect(RecordingLog.counts("dropped", [:]) == nil)
        #expect(RecordingLog.counts("outOfOrder", [.screen: 0]) == nil)
    }

    @Test func freeSpaceIsReadForAFolderThatExists() {
        #expect((RecordingLog.freeBytes(at: FileManager.default.temporaryDirectory) ?? 0) > 0)
    }
}
