// Copyright (c) 2026 Jelled Media, LLC.
// Source-available (CueCan Source-Available License, see LICENSE): not open source; no reuse in other products.

import Foundation
import ProjectKit
import Testing
@testable import CueCan

/// Smooth cut from the editor (docs/decisions.md, 102): finding the cut a gesture means, saying why one can't
/// be smoothed, and saving the change. Making the seam is the helper's, and tested in the package.
@MainActor
struct SmoothCutTests {
    /// Two clips of a 6 s take with a cut between them, 0–2 s and 3–6 s.
    private func makeModel() throws -> (EditorModel, ProjectFolder) {
        let folder = try ProjectFolder.create(at: FileManager.default.temporaryDirectory.appending(path: "cuecan-smooth-cut-\(UUID())"), title: "Smooth cut")
        let project = try folder.updateProject { project in
            project.addSource(name: "Take", origin: .recorded, tracks: [
                SourceTrack(kind: .camera, file: .inProject("recordings/camera.mov"),
                            media: MediaInfo(duration: 6, video: .init(width: 320, height: 180, frameRate: 30, captureRate: 30, codec: "avc1"))),
                SourceTrack(kind: .microphone, file: .inProject("recordings/mic.wav"),
                            media: MediaInfo(duration: 6, audio: .init(sampleRate: 48_000, channels: 1, codec: "lpcm"))),
            ])
        }
        let source = try #require(project.sources.first).id
        try folder.updateEdit(author: .system("Test"), reason: "Two clips") { edit in
            edit.main = [Clip(id: ClipID(number: 1), source: source, sourceIn: 0, sourceOut: 2),
                         Clip(id: ClipID(number: 2), source: source, sourceIn: 3, sourceOut: 6)]
            edit.nextClipNumber = 3
        }
        let model = EditorModel(folder: folder)
        model.loadForPreview()
        return (model, folder)
    }

    @Test func theCutNearATimeIsTheClipAfterIt() throws {
        let (model, folder) = try makeModel()
        defer { try? FileManager.default.removeItem(at: folder.url) }
        #expect(model.cut(near: 2.02, tolerance: 0.05) == ClipID(number: 2))
        #expect(model.cut(near: 1.5, tolerance: 0.05) == nil)
        // The start of the edit isn't a cut.
        #expect(model.cut(near: 0, tolerance: 0.05) == nil)
    }

    @Test func onlyACutThatCanBeSmoothedIsOffered() throws {
        let (model, folder) = try makeModel()
        defer { try? FileManager.default.removeItem(at: folder.url) }
        #expect(model.smoothCutProblem(for: ClipID(number: 1)) == "There's no cut before the first clip.")
        #expect(model.smoothCutProblem(for: ClipID(number: 2)) == nil)
    }

    @Test func turningItOnSavesTheEditAndTurningItOffSavesItAgain() throws {
        let (model, folder) = try makeModel()
        defer { try? FileManager.default.removeItem(at: folder.url) }
        model.setSmoothCut(true, for: [ClipID(number: 1), ClipID(number: 2)], processing: nil)
        // The first clip has no cut before it, so only the second's is smoothed.
        #expect(try folder.loadEdit().main.map(\.smoothJoin) == [false, true])
        #expect(try folder.history.headers().last?.reason == "Smooth cut")
        model.setSmoothCut(false, for: [ClipID(number: 2)], processing: nil)
        #expect(try folder.loadEdit().main.map(\.smoothJoin) == [false, false])
    }

    @Test func nothingSmoothedPlaysASeamBeforeItsMade() throws {
        let (model, folder) = try makeModel()
        defer { try? FileManager.default.removeItem(at: folder.url) }
        model.setSmoothCut(true, for: [ClipID(number: 2)], processing: nil)
        model.loadForPreview()
        #expect(model.isSmoothed(ClipID(number: 2)))
        #expect(model.smoothCutsReady.isEmpty)
    }
}
