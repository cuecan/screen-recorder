// Copyright (c) 2026 Jelled Media, LLC.
// Source-available (CueCan Source-Available License, see LICENSE): not open source; no reuse in other products.

// `cuecan-ml`: Smooth cut's speech infilling, run by the `cuecan` helper as a subprocess with a JSON jobs file.
// It reads and writes only the files it's given and never uses the network.

import CueCanML
import Foundation
import MLX

let processStart = Date()

let usage = """
    usage:
      cuecan-ml inspect-model --model <dir> [--default-vocos <dir>] [--machine]
      cuecan-ml smooth-join --model <dir> --jobs <jobs.json> --report <report.json> [--default-vocos <dir>] [--steps N] [--machine]
      cuecan-ml quantize --model <dir> --out <dir> --bits 8|4 [--group-size 64] [--default-vocos <dir>]
    """

/// Options as `--name value` pairs and bare `--flag`s.
struct Options {
    var values: [String: String] = [:]
    var flags: Set<String> = []

    init(_ arguments: ArraySlice<String>, flags known: Set<String>, values allowed: Set<String>) throws {
        var rest = arguments[...]
        while let argument = rest.popFirst() {
            guard argument.hasPrefix("--") else { throw CueCanMLError("Unexpected argument \(argument).") }
            let name = String(argument.dropFirst(2))
            if known.contains(name) {
                flags.insert(name)
            } else if allowed.contains(name) {
                guard let value = rest.popFirst() else { throw CueCanMLError("--\(name) needs a value.") }
                values[name] = value
            } else {
                throw CueCanMLError("Unknown option \(argument).")
            }
        }
    }

    func url(_ name: String) -> URL? { values[name].map { URL(filePath: $0).standardizedFileURL } }

    func required(_ name: String) throws -> URL {
        guard let url = url(name) else { throw CueCanMLError("--\(name) is required.") }
        return url
    }

    func integer(_ name: String) throws -> Int? {
        guard let text = values[name] else { return nil }
        guard let value = Int(text) else { throw CueCanMLError("--\(name) needs a whole number.") }
        return value
    }
}

func writeLine(_ text: String, to handle: FileHandle = .standardOutput) {
    handle.write(Data((text + "\n").utf8))
}

/// Usage errors exit 2, as the `cuecan` helper expects.
func usageError(_ message: String) -> Never {
    writeLine("cuecan-ml: \(message)\n\(usage)", to: .standardError)
    exit(2)
}

/// Points MLX at its metallib when it isn't beside the executable. In the app it's in `Contents/Resources`,
/// since code signing refuses a file that isn't code in `Contents/Helpers`; the environment variable is for a
/// build run from SwiftPM's folder.
if let metallib = ProcessInfo.processInfo.environment["CUECAN_ML_METALLIB"], !metallib.isEmpty {
    GPU.metallib = URL(filePath: metallib)
} else if let executable = Bundle.main.executableURL?.resolvingSymlinksInPath() {
    let folder = executable.deletingLastPathComponent()
    let resources = folder.deletingLastPathComponent().appending(path: "Resources/mlx.metallib")
    if !FileManager.default.fileExists(atPath: folder.appending(path: "mlx.metallib").path(percentEncoded: false)),
       FileManager.default.fileExists(atPath: resources.path(percentEncoded: false)) {
        GPU.metallib = resources
    }
}

let arguments = CommandLine.arguments
guard arguments.count >= 2 else { usageError("Name a command.") }
let command = arguments[1]
let rest = arguments.dropFirst(2)

switch command {
case "inspect-model":
    let options: Options
    let model: URL
    do {
        options = try Options(rest, flags: ["machine"], values: ["model", "default-vocos"])
        model = try options.required("model")
    } catch { usageError(error.localizedDescription) }
    let inspection = Inspection.inspect(folder: model, defaultVocos: options.url("default-vocos"))
    writeLine(options.flags.contains("machine") ? Inspection.json(inspection) : inspection.summary)
    exit(options.flags.contains("machine") || inspection.readable ? 0 : 1)

case "smooth-join":
    let options: Options
    let model: URL, jobs: URL, report: URL
    let steps: Int?
    do {
        options = try Options(rest, flags: ["machine"], values: ["model", "jobs", "report", "default-vocos", "steps"])
        model = try options.required("model")
        jobs = try options.required("jobs")
        report = try options.required("report")
        steps = try options.integer("steps")
    } catch { usageError(error.localizedDescription) }
    let machine = options.flags.contains("machine")
    do {
        try SmoothJoinRun.run(
            model: model, jobs: jobs, report: report, defaultVocos: options.url("default-vocos"), steps: steps,
            processStart: processStart
        ) { event in
            if machine { writeLine(event) } else { writeLine(event, to: .standardError) }
        }
        exit(0)
    } catch {
        let message = (error as? CueCanMLError)?.message ?? error.localizedDescription
        if machine { writeLine(SmoothJoinRun.failure(message)) }
        writeLine("cuecan-ml: \(message)", to: .standardError)
        exit(1)
    }

case "quantize":
    let options: Options
    let model: URL, output: URL
    let bits: Int, groupSize: Int
    do {
        options = try Options(rest, flags: [], values: ["model", "out", "bits", "group-size", "default-vocos"])
        model = try options.required("model")
        output = try options.required("out")
        guard let b = try options.integer("bits") else { throw CueCanMLError("--bits is required.") }
        bits = b
        groupSize = try options.integer("group-size") ?? 64
    } catch { usageError(error.localizedDescription) }
    do {
        try QuantizeRun.run(
            model: model, output: output, bits: bits, groupSize: groupSize, defaultVocos: options.url("default-vocos"))
        writeLine("Quantized to \(bits)-bit, groups of \(groupSize): \(output.path)")
        exit(0)
    } catch {
        writeLine("cuecan-ml: \((error as? CueCanMLError)?.message ?? error.localizedDescription)", to: .standardError)
        exit(1)
    }

case "help", "--help", "-h":
    writeLine(usage)
    exit(0)

default:
    usageError("Unknown command \(command).")
}
