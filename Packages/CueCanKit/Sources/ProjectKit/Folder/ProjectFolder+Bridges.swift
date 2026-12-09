// Copyright (c) 2026 Jelled Media, LLC.
// Source-available (CueCan Source-Available License, see LICENSE): not open source; no reuse in other products.

import Foundation

/// The seams of smoothed cuts, in `audio/bridges/`: one 48 kHz mono WAV per cut, named by its
/// ``SmoothJoinKey``, and `model.json`, the model they were made with (``SmoothCutModel``). Like the rest of
/// `audio/`, everything here can be made again, so none of it is snapshotted.
extension ProjectFolder {
    public static let bridgeModelFileName = "model.json"

    public var bridgesURL: URL {
        url(for: .audio).appending(path: "bridges", directoryHint: .isDirectory)
    }

    /// Where a seam is stored, whether or not it has been made.
    public func bridgeURL(for key: SmoothJoinKey) -> URL {
        bridgesURL.appending(path: "\(key.value).wav")
    }

    /// The seam made for a key, if it's there.
    public func existingBridgeURL(for key: SmoothJoinKey) -> URL? {
        let fileURL = bridgeURL(for: key)
        return FileManager.default.fileExists(atPath: fileURL.path(percentEncoded: false)) ? fileURL : nil
    }

    /// Whether any seam is stored, whether or not the edit still plays it.
    public var hasBridges: Bool {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: bridgesURL.path(percentEncoded: false))) ?? []
        return names.contains { $0.hasSuffix(".wav") && !$0.hasPrefix(".") }
    }

    /// The model the seams were last made with, or nil if none has been made.
    public func smoothCutModel() -> SmoothCutModel? {
        let fileURL = bridgesURL.appending(path: Self.bridgeModelFileName)
        guard FileManager.default.fileExists(atPath: fileURL.path(percentEncoded: false)) else { return nil }
        return try? read(fileURL)
    }

    /// A new file in `audio/bridges/` to write a seam to before installing it, on the same volume so the
    /// install is one step. Pruning leaves it alone.
    public func temporaryBridgeURL() throws -> URL {
        try createBridgesFolder()
        return bridgesURL.appending(path: ".\(UUID().uuidString).partial.wav")
    }

    /// Records the model every seam the edit needs was made with, so the preview and the export play them.
    public func saveSmoothCutModel(_ model: SmoothCutModel) throws {
        try withLock {
            try createBridgesFolder()
            try write(model, to: bridgesURL.appending(path: Self.bridgeModelFileName))
        }
    }

    /// Moves a finished seam into place under its key, replacing any made before. The file is moved in one
    /// step, so a reader sees either no seam or the whole of it.
    public func installBridge(_ file: URL, for key: SmoothJoinKey) throws {
        try withLock {
            try createBridgesFolder()
            let destination = bridgeURL(for: key)
            do {
                _ = try FileManager.default.replaceItemAt(destination, withItemAt: file)
            } catch {
                throw ProjectFolderError.couldNotWrite(destination, error.localizedDescription)
            }
        }
    }

    /// Ends a pass that made seams, under the lock and against the edit as it is now, since it may have
    /// changed while the model ran: records `model`, if given, then removes every seam that neither `kept`
    /// names nor the current edit needs with the model on record.
    public func settleBridges(recording model: SmoothCutModel?, keeping kept: Set<SmoothJoinKey>) throws {
        try withLock {
            if let model, smoothCutModel() != model {
                try createBridgesFolder()
                try write(model, to: bridgesURL.appending(path: Self.bridgeModelFileName))
            }
            var keys = kept
            let edit = try loadEdit()
            if let recorded = smoothCutModel(), edit.main.contains(where: \.smoothJoin) {
                let project = try loadProject()
                var spellings: [SourceID: VocabularySpellings] = [:]
                for source in project.sources {
                    spellings[source.id] = try currentSpellings(for: source.id, terms: project.vocabulary)
                }
                let needed = SmoothJoinPlan.joins(project: project, edit: edit, transcripts: try loadTranscripts(fixedBy: edit), spellings: spellings,
                                                  primaryAudio: primaryAudio(project: project, edit: edit), folder: url, model: recorded).joins
                keys.formUnion(needed.map(\.key))
            }
            pruneBridges(keeping: keys)
        }
    }

    /// Removes the seams no key in `keys` names. An export already waiting keeps its own hard links to the
    /// seams it plays (`ExportAudioSnapshot`), so removing one here never takes it from under an export.
    ///
    /// - Returns: How many were removed.
    @discardableResult
    public func pruneBridges(keeping keys: Set<SmoothJoinKey>) -> Int {
        let manager = FileManager.default
        let kept = Set(keys.map { "\($0.value).wav" })
        let names = (try? manager.contentsOfDirectory(atPath: bridgesURL.path(percentEncoded: false))) ?? []
        var removed = 0
        // A name starting with a dot is a seam still being written.
        for name in names where name.hasSuffix(".wav") && !name.hasPrefix(".") && !kept.contains(name) {
            if (try? manager.removeItem(at: bridgesURL.appending(path: name))) != nil { removed += 1 }
        }
        return removed
    }

    private func createBridgesFolder() throws(ProjectFolderError) {
        do {
            try FileManager.default.createDirectory(at: bridgesURL, withIntermediateDirectories: true)
        } catch {
            throw .couldNotWrite(bridgesURL, error.localizedDescription)
        }
    }
}
