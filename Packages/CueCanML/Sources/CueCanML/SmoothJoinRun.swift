// Copyright (c) 2026 Jelled Media, LLC.
// Source-available (CueCan Source-Available License, see LICENSE): not open source; no reuse in other products.

import Darwin
import Foundation
import MLX

/// The jobs file `cuecan-ml smooth-join` reads.
public struct SmoothJoinJobs: Decodable, Sendable {
    public struct Job: Decodable, Sendable {
        public var id: String
        public var wav: String
        public var text: String
        public var spanStart: Double
        public var spanEnd: Double
        public var seed: UInt64?
        public var out: String
        /// A `.npy` of starting noise in place of the seeded noise. Only for checking against another
        /// implementation fed the same noise.
        public var noise: String?
    }

    public var steps: Int?
    public var cfgStrength: Double?
    public var swayCoef: Double?
    public var jobs: [Job]
}

/// The report `cuecan-ml smooth-join` writes.
public struct SmoothJoinReport: Encodable, Sendable {
    public struct JobResult: Encodable, Sendable {
        public var id: String
        public var ok: Bool
        public var seconds: Double?
        public var maskStart: Double?
        public var maskEnd: Double?
        public var outputSeconds: Double?
        public var error: String?
    }

    public var weightsVersion: String
    public var steps: Int
    public var cfgStrength: Double
    public var swayCoef: Double
    public var loadSeconds: Double
    public var peakRssMB: Double
    public var peakGPUMemoryMB: Double
    public var jobs: [JobResult]
}

/// Runs a jobs file against a model folder.
public enum SmoothJoinRun {
    /// Loads the model, runs every job and writes the report. `emit` receives each JSON Lines event.
    /// A job that fails is reported and the rest still run; a model or jobs file that can't be used throws.
    public static func run(
        model folderURL: URL, jobs jobsURL: URL, report reportURL: URL, defaultVocos: URL?, steps stepsFlag: Int?,
        processStart: Date, emit: (String) -> Void
    ) throws {
        let jobsFile: SmoothJoinJobs
        do {
            jobsFile = try JSONDecoder().decode(SmoothJoinJobs.self, from: Data(contentsOf: jobsURL))
        } catch {
            throw CueCanMLError("The jobs file can't be read.")
        }
        let folder = try ModelFolder(url: folderURL, defaultVocos: defaultVocos)
        let weightsVersion = try folder.weightsVersion()
        let steps = stepsFlag ?? jobsFile.steps ?? folder.defaults.steps
        let cfg = jobsFile.cfgStrength ?? folder.defaults.cfgStrength
        let sway = jobsFile.swayCoef ?? folder.defaults.swayCoef
        guard steps > 0, steps <= 256 else { throw CueCanMLError("Steps can be 1 to 256, not \(steps).") }

        let infiller = Infiller(model: try LoadedModel(folder: folder))
        let loadSeconds = Date().timeIntervalSince(processStart)
        emit(Inspection.json(Event(event: "loaded", weightsVersion: weightsVersion, loadSeconds: loadSeconds)))

        var results: [SmoothJoinReport.JobResult] = []
        for (index, job) in jobsFile.jobs.enumerated() {
            let started = Date()
            var result = SmoothJoinReport.JobResult(id: job.id, ok: false)
            do {
                let audio = try WAVFiles.readMono(URL(filePath: job.wav), sampleRate: MelSpectrogram.sampleRate)
                let noise = try job.noise.map { try loadArray(url: URL(filePath: $0)) }
                let output = try infiller.run(
                    InfillRequest(
                        audio: audio, text: job.text, spanStart: job.spanStart, spanEnd: job.spanEnd,
                        seed: job.seed ?? 0, steps: steps, cfgStrength: Float(cfg), swayCoef: Float(sway)),
                    noise: noise)
                try WAVFiles.writeMonoFloat(output.samples, sampleRate: MelSpectrogram.sampleRate, to: URL(filePath: job.out))
                result.ok = true
                result.maskStart = output.maskStart
                result.maskEnd = output.maskEnd
                result.outputSeconds = Double(output.samples.count) / Double(MelSpectrogram.sampleRate)
            } catch let error as CueCanMLError {
                result.error = error.message
            } catch {
                result.error = "The job failed: \(error.localizedDescription)"
            }
            let seconds = Date().timeIntervalSince(started)
            if result.ok { result.seconds = seconds }
            results.append(result)
            emit(
                Inspection.json(
                    Event(event: "job", id: job.id, index: index + 1, total: jobsFile.jobs.count, ok: result.ok,
                        seconds: seconds)))
        }

        let report = SmoothJoinReport(
            weightsVersion: weightsVersion, steps: steps, cfgStrength: cfg, swayCoef: sway, loadSeconds: loadSeconds,
            peakRssMB: peakResidentMB(), peakGPUMemoryMB: Double(Memory.peakMemory) / 1_048_576, jobs: results)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        do {
            try encoder.encode(report).write(to: reportURL, options: .atomic)
        } catch {
            throw CueCanMLError("The report can't be written.")
        }
        emit(Inspection.json(Event(event: "done", report: reportURL.path)))
    }

    /// The process's peak resident memory. macOS reports `ru_maxrss` in bytes.
    public static func peakResidentMB() -> Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        return Double(usage.ru_maxrss) / 1_048_576
    }

    /// One JSON Lines event on stdout.
    struct Event: Encodable {
        var event: String
        var weightsVersion: String?
        var loadSeconds: Double?
        var id: String?
        var index: Int?
        var total: Int?
        var ok: Bool?
        var seconds: Double?
        var report: String?
        var message: String?
    }

    public static func failure(_ message: String) -> String {
        Inspection.json(Event(event: "failed", message: message))
    }
}
