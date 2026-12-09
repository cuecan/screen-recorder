// Copyright (c) 2026 Jelled Media, LLC.
// Source-available (CueCan Source-Available License, see LICENSE): not open source; no reuse in other products.

internal import FluidAudio
import Foundation
import ProjectKit

extension SpeechModels {
    /// The three speech models as Settings lists them (docs/decisions.md, 103): where each is, and whether
    /// its files are all there and can be read. Reading a file's first bytes stands in for loading the
    /// model, which takes seconds; whether a readable model also loads is shown by the first transcription.
    public static var localModels: [LocalModel] {
        let parakeetFolder = AsrModels.defaultCacheDirectory(for: .v3)
        // FluidAudio keeps the model beside the folder it's asked about, under the repository's name without
        // its "-coreml" (`AsrModels.repoPath`, which isn't public).
        let parakeet = [parakeetFolder, parakeetFolder.deletingLastPathComponent().appending(path: "parakeet-tdt-0.6b-v3", directoryHint: .isDirectory)]
            .first { FileManager.default.fileExists(atPath: $0.path(percentEncoded: false)) } ?? parakeetFolder
        let vocabulary = CtcModels.defaultCacheDirectory(for: .ctc110m)
        return [
            LocalModel(id: "parakeet-tdt-v3", name: "Parakeet TDT v3", role: "Transcribes", runtime: .coreML,
                       path: parakeet.path(percentEncoded: false),
                       state: state(of: parakeet, complete: AsrModels.modelsExist(at: parakeetFolder, version: .v3))),
            LocalModel(id: "parakeet-ctc-110m", name: "Parakeet CTC 110M", role: "Spells your vocabulary and times fixed words", runtime: .coreML,
                       path: vocabulary.path(percentEncoded: false),
                       state: state(of: vocabulary, complete: CtcModels.modelsExist(at: vocabulary))),
            LocalModel(id: "nemotron-timing", name: "Nemotron 3.5 timing head", role: "Times each word", runtime: .coreML,
                       path: WordTimer.directory.path(percentEncoded: false),
                       state: state(of: WordTimer.directory, complete: WordTimer.isInstalled)),
        ]
    }

    /// Missing when nothing is there, unreadable when files are missing or a compiled model's files can't be
    /// read, readable otherwise.
    static func state(of folder: URL, complete: Bool) -> LocalModel.State {
        let manager = FileManager.default
        guard manager.fileExists(atPath: folder.path(percentEncoded: false)) else { return .missing }
        guard complete else { return .unreadable("Some of its files are missing. Download the speech models again.") }
        let enumerator = manager.enumerator(at: folder, includingPropertiesForKeys: nil)
        while let url = enumerator?.nextObject() as? URL {
            let name = url.lastPathComponent
            guard name == "coremldata.bin" || name == "weight.bin" || name == "model.mil" else { continue }
            if !isReadable(url) {
                return .unreadable("\(url.deletingLastPathComponent().lastPathComponent)/\(name) can't be read. Download the speech models again.")
            }
        }
        return .readable
    }

    /// Whether a file opens and has at least one byte.
    static func isReadable(_ url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        return ((try? handle.read(upToCount: 1)) ?? nil)?.isEmpty == false
    }
}
