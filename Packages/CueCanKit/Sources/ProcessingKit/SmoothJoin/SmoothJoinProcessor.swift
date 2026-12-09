// Copyright (c) 2026 Jelled Media, LLC.
// Source-available (CueCan Source-Available License, see LICENSE): not open source; no reuse in other products.

import AudioKit
import Foundation
import ProjectKit

/// Makes the seams of an edit's smoothed cuts that haven't been made yet (docs/decisions.md, 102).
///
/// For each one, the window of voice either side of the cut (``SmoothJoinPlan``) is joined as the plain cut
/// plays it, taken to the model's 24 kHz, and handed to `cuecan-ml` with the span to regenerate and the words
/// said. The model's window comes back at 24 kHz; it's taken back to 48 kHz, and the seam is spliced out of it
/// (``SmoothJoinSplice``) and stored under its key in `audio/bridges/`. The project's lock is held only to
/// read the edit and to install each seam, never while the model runs, so editing carries on meanwhile.
public struct SmoothJoinProcessor: Sendable {
    /// The model's own rate, F5-TTS's and Vocos's.
    static let modelRate = 24_000.0
    /// The rate of the voice in `audio/` and of the composition.
    static let rate = 48_000.0

    public let helper: SmoothCutHelper

    public init(helper: SmoothCutHelper = .locate()) {
        self.helper = helper
    }

    /// Makes every missing seam, then records the model they were made with and removes seams the edit no
    /// longer uses. With nothing smoothed, it does nothing and needs no model.
    public func process(_ folder: ProjectFolder, progress: @escaping @Sendable (ProcessingProgress) -> Void = { _ in }) async throws -> SmoothJoinReport {
        var report = SmoothJoinReport()
        let (project, edit, transcripts, spellings) = try folder.withLock {
            let project = try folder.loadProject()
            let edit = try folder.loadEdit()
            var spellings: [SourceID: VocabularySpellings] = [:]
            for source in project.sources {
                spellings[source.id] = try folder.currentSpellings(for: source.id, terms: project.vocabulary)
            }
            return (project, edit, try folder.loadTranscripts(fixedBy: edit), spellings)
        }
        guard edit.main.contains(where: \.smoothJoin) else {
            try folder.settleBridges(recording: nil, keeping: [])
            return report
        }

        let model: SmoothCutModel
        switch await helper.inspect() {
        case .readable(let inspection):
            guard let found = inspection.model else { fallthrough }
            model = found
        case .missing:
            report.modelProblem = "Smooth cut's model isn't on this Mac, so smoothed cuts play as plain cuts."
            // Seams made before still play; only those the edit no longer needs go.
            try folder.settleBridges(recording: nil, keeping: [])
            return report
        case .unreadable(let reason):
            report.modelProblem = "Smooth cut's model can't be used: \(reason)"
            try folder.settleBridges(recording: nil, keeping: [])
            return report
        }

        let primaryAudio = folder.primaryAudio(project: project, edit: edit)
        let plan = SmoothJoinPlan.joins(project: project, edit: edit, transcripts: transcripts, spellings: spellings,
                                        primaryAudio: primaryAudio, folder: folder.url, model: model)
        for (clip, skip) in plan.skipped { report.skipped[clip] = Self.describe(skip) }
        let missing = plan.joins.filter { folder.existingBridgeURL(for: $0.key) == nil }
        report.alreadyMade = plan.joins.count - missing.count

        if !missing.isEmpty {
            let work = FileManager.default.temporaryDirectory.appending(path: "cuecan-smooth-\(UUID().uuidString)", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: work) }

            // Each window as it plays, kept at 48 kHz for the splice.
            var windows: [ClipID: [Float]] = [:]
            var jobs: [SmoothCutHelper.Job] = []
            for join in missing {
                try Task.checkCancellation()
                do {
                    let window = try await Self.window(for: join)
                    windows[join.clip] = window
                    let input = work.appending(path: "\(join.clip)-in.wav")
                    try AudioFileWriter.writeWAV(try AudioSamples(samples: window, sampleRate: Self.rate).resampled(to: Self.modelRate), to: input)
                    jobs.append(.init(id: join.clip.description, wav: input.path(percentEncoded: false), text: join.text,
                                      spanStart: join.span.start, spanEnd: join.span.end, seed: 0,
                                      out: work.appending(path: "\(join.clip)-out.wav").path(percentEncoded: false)))
                } catch {
                    report.failures[join.clip] = "Couldn't read the voice either side of the cut. \(error.localizedDescription)"
                }
            }
            if !jobs.isEmpty {
                // Progress names the source of the cut just finished.
                let clipSources = Dictionary(edit.main.map { ($0.id.description, $0.source) }, uniquingKeysWith: { first, _ in first })
                let sources = jobs.map { clipSources[$0.id] ?? SourceID(number: 0) }
                progress(ProcessingProgress(stage: .smoothingCuts, source: sources[0],
                                            message: jobs.count == 1 ? "Smoothing a cut" : "Smoothing \(jobs.count) cuts"))
                let request = SmoothCutHelper.Jobs(steps: model.steps, cfgStrength: model.cfgStrength, swayCoef: model.swayCoef, jobs: jobs)
                let result = try await helper.run(request, in: work) { done, total in
                    progress(ProcessingProgress(stage: .smoothingCuts, source: sources[max(0, min(done, sources.count) - 1)],
                                                message: "Smoothed \(done) of \(total) cuts"))
                }
                let entries = Dictionary(result.jobs.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
                for join in missing {
                    guard let window = windows[join.clip], let job = jobs.first(where: { $0.id == join.clip.description }) else { continue }
                    try Task.checkCancellation()
                    guard let entry = entries[job.id], entry.ok else {
                        report.failures[join.clip] = entries[job.id]?.error ?? "The model didn't make this seam."
                        continue
                    }
                    do {
                        let generated = try await AudioFileReader.readMono(URL(filePath: job.out), sampleRate: Self.rate).samples
                        let splice = SmoothJoinSplice.bridge(original: window, generated: generated, span: join.span, rate: Self.rate)
                        let file = try folder.temporaryBridgeURL()
                        try AudioFileWriter.writeWAV(AudioSamples(samples: splice.samples, sampleRate: Self.rate), to: file)
                        try folder.installBridge(file, for: join.key)
                        report.made.append(join.clip)
                    } catch {
                        report.failures[join.clip] = "Couldn't save the seam. \(error.localizedDescription)"
                    }
                }
            }
        }

        // The seams play once the model they were made with is recorded. A model that made none of the seams it
        // was asked for isn't recorded, so the seams an earlier model made keep playing. A seam neither model
        // needs for the edit as it is now goes; a waiting export keeps its own link to any it plays.
        let madeNone = report.made.isEmpty && !report.failures.isEmpty
        try folder.settleBridges(recording: madeNone ? nil : model, keeping: Set(plan.joins.map(\.key)))
        return report
    }

    /// The voice either side of a cut, joined as the plain cut plays it, at 48 kHz.
    static func window(for join: SmoothJoinPlan.Join) async throws -> [Float] {
        let outgoing = try await AudioFileReader.readMono(join.outgoingFile, sampleRate: rate, timeRange: join.outgoingWindow).samples
        let incoming = try await AudioFileReader.readMono(join.incomingFile, sampleRate: rate, timeRange: join.incomingWindow).samples
        // Exactly the window's length either side, so the cut is where the plan says it is.
        func fitted(_ samples: [Float], seconds: TimeInterval) -> [Float] {
            let count = Int((seconds * rate).rounded())
            return samples.count >= count ? Array(samples.prefix(count)) : samples + Array(repeating: 0, count: count - samples.count)
        }
        return SmoothJoinSplice.plainJoin(fitted(outgoing, seconds: join.outgoingWindow.duration),
                                          fitted(incoming, seconds: join.incomingWindow.duration), rate: rate)
    }

    static func describe(_ skip: SmoothJoinPlan.Skip) -> String {
        switch skip {
        case .ineligible(let problem):
            EditError.cannotSmoothJoin(ClipID(number: 0), problem).errorDescription?
                .replacingOccurrences(of: "Clip c_0", with: "This clip") ?? "This cut can't be smoothed."
        case .noVoice:
            "There's no voice on one side of this cut to smooth."
        }
    }
}
