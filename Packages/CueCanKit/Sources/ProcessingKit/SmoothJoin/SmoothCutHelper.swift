// Copyright (c) 2026 Jelled Media, LLC.
// Source-available (CueCan Source-Available License, see LICENSE): not open source; no reuse in other products.

import Foundation
import ProjectKit
import Synchronization

/// Smooth cut's model helper, `cuecan-ml`, and the weights it runs (docs/decisions.md, 102).
///
/// The model runs on MLX in a helper of its own, beside `cuecan` in `Contents/Helpers/`, so neither this
/// package nor the app links MLX. This finds the helper and the weights, and speaks the helper's JSON.
public struct SmoothCutHelper: Sendable {
    /// Where the weights in use came from.
    public enum Origin: String, Sendable, Codable {
        /// `CUECAN_SMOOTH_CUT_MODEL`, for development and tests.
        case environment
        /// The folder the creator chose in Settings.
        case custom
        /// CueCan's own: in the app, or in Application Support on a development Mac.
        case standard
    }

    /// The `cuecan-ml` executable, or nil when this copy of CueCan doesn't have it.
    public let executable: URL?
    /// The weights folder in use, which may not exist.
    public let model: URL
    public let origin: Origin
    /// CueCan's own weights folder, whose Vocos a custom folder without one borrows.
    public let standardModel: URL

    public init(executable: URL?, model: URL, origin: Origin, standardModel: URL) {
        self.executable = executable
        self.model = model
        self.origin = origin
        self.standardModel = standardModel
    }

    /// Finds the helper and the weights: `CUECAN_SMOOTH_CUT_MODEL`, then the folder chosen in Settings, then
    /// CueCan's own, in the app's `Contents/Resources/Models` or else Application Support's `CueCan/Models`.
    public static func locate(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        chosenFolder: String? = UserDefaults(suiteName: SmoothCutModelSetting.defaultsDomain)?.string(forKey: SmoothCutModelSetting.defaultsKey),
        executableURL: URL? = Bundle.main.executableURL,
        applicationSupport: URL? = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
    ) -> SmoothCutHelper {
        let manager = FileManager.default
        func exists(_ url: URL) -> Bool { manager.fileExists(atPath: url.path(percentEncoded: false)) }
        let helpers = executableURL?.resolvingSymlinksInPath().deletingLastPathComponent()

        var executable: URL?
        if let path = environment[SmoothCutModelSetting.helperEnvironmentKey], !path.isEmpty {
            executable = URL(filePath: path)
        } else if let helpers, exists(helpers.appending(path: "cuecan-ml")) {
            executable = helpers.appending(path: "cuecan-ml")
        } else if let helpers {
            executable = developmentHelper(above: helpers)
        }

        let bundled = helpers?.deletingLastPathComponent().appending(path: "Resources/Models/\(SmoothCutModelSetting.folderName)", directoryHint: .isDirectory)
        let supported = applicationSupport?.appending(path: "CueCan/Models/\(SmoothCutModelSetting.folderName)", directoryHint: .isDirectory)
        let inBundle = helpers?.lastPathComponent == "Helpers"
        let standard = [bundled, supported].compactMap { $0 }.first(where: exists)
            ?? (inBundle ? bundled : supported) ?? URL(filePath: SmoothCutModelSetting.folderName, directoryHint: .isDirectory)

        if let path = environment[SmoothCutModelSetting.environmentKey], !path.isEmpty {
            return SmoothCutHelper(executable: executable, model: URL(filePath: path, directoryHint: .isDirectory), origin: .environment, standardModel: standard)
        }
        if let chosenFolder, !chosenFolder.isEmpty {
            return SmoothCutHelper(executable: executable, model: URL(filePath: chosenFolder, directoryHint: .isDirectory), origin: .custom, standardModel: standard)
        }
        return SmoothCutHelper(executable: executable, model: standard, origin: .standard, standardModel: standard)
    }

    /// A `cuecan-ml` built in this checkout, for `swift run cuecan` and the tests: `scripts/build-cuecan-ml.sh`'s
    /// output, found by walking up from the running executable to the repository.
    private static func developmentHelper(above folder: URL) -> URL? {
        var current = folder
        for _ in 0..<8 {
            for candidate in ["build/cuecan-ml/cuecan-ml", "Packages/CueCanML/.build/release/cuecan-ml"] {
                let url = current.appending(path: candidate)
                if FileManager.default.isExecutableFile(atPath: url.path(percentEncoded: false)) { return url }
            }
            let parent = current.deletingLastPathComponent()
            guard parent != current else { break }
            current = parent
        }
        return nil
    }

    // MARK: - Inspecting the weights

    /// What `cuecan-ml inspect-model --machine` says about a weights folder.
    public struct Inspection: Codable, Equatable, Sendable {
        public struct Quantization: Codable, Equatable, Sendable {
            public var bits: Int
            public var groupSize: Int
        }

        public struct Defaults: Codable, Equatable, Sendable {
            public var steps: Int
            public var cfgStrength: Double
            public var swayCoef: Double
            public var seamSeconds: Double?
        }

        public var readable: Bool
        public var modelPath: String?
        public var vocosPath: String?
        public var weightsVersion: String?
        public var layout: String?
        public var dtype: String?
        public var quantization: Quantization?
        public var vocabSize: Int?
        public var defaults: Defaults?
        /// Why it can't be used, in words a creator understands.
        public var reason: String?

        public init(readable: Bool, weightsVersion: String? = nil, defaults: Defaults? = nil, reason: String? = nil) {
            self.readable = readable
            self.weightsVersion = weightsVersion
            self.defaults = defaults
            self.reason = reason
        }

        /// The model and sampler settings the seams are made and keyed with, when it's readable.
        public var model: SmoothCutModel? {
            guard readable, let weightsVersion else { return nil }
            return SmoothCutModel(weightsVersion: weightsVersion, steps: defaults?.steps ?? 32,
                                  cfgStrength: defaults?.cfgStrength ?? 2, swayCoef: defaults?.swayCoef ?? -1)
        }
    }

    /// The state of the weights, in the words Settings shows.
    public enum State: Equatable, Sendable {
        case readable(Inspection)
        case missing
        case unreadable(String)
    }

    /// Whether the weights are there and the helper can read them. It reads the files' headers and checks
    /// their shapes without running the model.
    public func inspect() async -> State {
        guard FileManager.default.fileExists(atPath: model.path(percentEncoded: false)) else {
            return origin == .standard ? .missing : .unreadable("The chosen folder isn't there any more.")
        }
        guard let executable, FileManager.default.isExecutableFile(atPath: executable.path(percentEncoded: false)) else {
            return .unreadable("Smooth cut's helper isn't in this copy of CueCan.")
        }
        do {
            let output = try await CommandRunner.run(executable: executable, arguments: [
                "inspect-model", "--model", model.path(percentEncoded: false),
                "--default-vocos", standardModel.path(percentEncoded: false), "--machine",
            ])
            guard let line = output.standardOutput.split(separator: "\n").last,
                  let inspection = try? JSONDecoder().decode(Inspection.self, from: Data(line.utf8))
            else {
                return .unreadable("Smooth cut's helper couldn't check the model.")
            }
            if inspection.readable, inspection.model != nil { return .readable(inspection) }
            return .unreadable(inspection.reason ?? "The model can't be read.")
        } catch is CancellationError {
            return .unreadable("Checking the model was stopped.")
        } catch {
            return .unreadable("Smooth cut's helper couldn't start: \(error.localizedDescription)")
        }
    }

    /// Settings' row for Smooth cut.
    public func localModel() async -> LocalModel {
        let state: LocalModel.State
        switch await inspect() {
        case .readable: state = .readable
        case .missing: state = .missing
        case .unreadable(let reason): state = .unreadable(reason)
        }
        return LocalModel(id: "smooth-cut", name: "Smooth cut", role: "Smooths the voice across a cut", runtime: .mlx,
                          path: model.path(percentEncoded: false), isCustom: origin != .standard, state: state)
    }

    // MARK: - Making seams

    /// One window for the helper to fill, as `cuecan-ml smooth-join` reads it.
    struct Job: Codable, Equatable {
        var id: String
        var wav: String
        var text: String
        var spanStart: Double
        var spanEnd: Double
        var seed: Int
        var out: String
    }

    struct Jobs: Codable {
        var steps: Int
        var cfgStrength: Double
        var swayCoef: Double
        var jobs: [Job]
    }

    /// The helper's report.
    struct Report: Codable {
        struct Entry: Codable {
            var id: String
            var ok: Bool
            var error: String?
        }

        var weightsVersion: String?
        var jobs: [Entry]
    }

    /// One line of the helper's progress.
    struct Event: Codable {
        var event: String
        var index: Int?
        var total: Int?
        var message: String?
    }

    /// Runs the helper on every job. `progress` gets how many have finished and how many there are.
    func run(_ jobs: Jobs, in directory: URL, progress: @escaping @Sendable (Int, Int) -> Void) async throws -> Report {
        guard let executable else { throw ProcessingError.smoothCut("Smooth cut's helper isn't in this copy of CueCan.") }
        let jobsURL = directory.appending(path: "jobs.json")
        let reportURL = directory.appending(path: "report.json")
        try JSONEncoder().encode(jobs).write(to: jobsURL)
        let failed = Mutex<String?>(nil)
        let output = try await CommandRunner.run(executable: executable, arguments: [
            "smooth-join", "--model", model.path(percentEncoded: false), "--jobs", jobsURL.path(percentEncoded: false),
            "--report", reportURL.path(percentEncoded: false), "--default-vocos", standardModel.path(percentEncoded: false),
            "--steps", String(jobs.steps), "--machine",
        ], onStandardOutput: { line in
            guard let event = try? JSONDecoder().decode(Event.self, from: Data(line.utf8)) else { return }
            if event.event == "job", let index = event.index, let total = event.total { progress(index, total) }
            if event.event == "failed" { failed.withLock { $0 = event.message } }
        })
        let failure = failed.withLock { $0 }
        guard output.status == 0, let data = try? Data(contentsOf: reportURL), let report = try? JSONDecoder().decode(Report.self, from: data) else {
            let reason = failure ?? output.standardError.split(separator: "\n").last.map(String.init) ?? "it stopped without a report."
            throw ProcessingError.smoothCut("Smooth cut's helper failed: \(reason)")
        }
        return report
    }
}
