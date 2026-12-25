// Copyright (c) 2026 Jelled Media, LLC.
// Source-available (CueCan Source-Available License, see LICENSE): not open source; no reuse in other products.

import Foundation
import Testing
import ProjectKit

struct CommandRunnerTests {
    @Test func drainsBothPipesWhileTheHelperRuns() async throws {
        let output = try await CommandRunner.run(executable: URL(filePath: "/bin/sh"), arguments: [
            "-c", "/usr/bin/head -c 262144 /dev/zero; /usr/bin/head -c 262144 /dev/zero >&2",
        ])
        #expect(output.status == 0)
        #expect(output.standardOutput.utf8.count == 262144)
        #expect(output.standardError.utf8.count == 262144)
    }

    /// A helper's short lines, a download's progress say, are passed on as it writes them, not saved up
    /// until it exits.
    @Test func aLineArrivesWhileTheHelperIsStillRunning() async throws {
        // The helper goes on only once its first line has been passed on, so nothing here depends on timing:
        // a line held back until the helper exits leaves it waiting until it gives up.
        let received = FileManager.default.temporaryDirectory.appending(path: "cuecan-line-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: received) }
        let output = try await CommandRunner.run(executable: URL(filePath: "/bin/sh"), arguments: [
            "-c", "echo first; for i in $(/usr/bin/seq 500); do [ -e \"$0\" ] && exit 0; /bin/sleep 0.02; done; exit 1",
            received.path(percentEncoded: false),
        ], onStandardOutput: { line in
            if line == "first" { FileManager.default.createFile(atPath: received.path(percentEncoded: false), contents: nil) }
        })
        #expect(output.status == 0, "The first line arrived only after the helper had finished.")
    }

    @Test func cancellationStopsTheHelper() async throws {
        let clock = ContinuousClock()
        let started = clock.now
        let task = Task {
            try await CommandRunner.run(executable: URL(filePath: "/bin/sleep"), arguments: ["10"])
        }
        try await Task.sleep(for: .milliseconds(100))
        task.cancel()
        do {
            _ = try await task.value
            Issue.record("The cancelled helper returned success")
        } catch is CancellationError {
            #expect(started.duration(to: clock.now) < .seconds(3))
        }
    }

    @Test func cancellationBeforeLaunchAndLaunchFailureFinishReaders() async {
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await CommandRunner.run(executable: URL(filePath: "/bin/sleep"), arguments: ["10"])
        }
        await #expect(throws: CancellationError.self) { try await task.value }
        await #expect(throws: (any Error).self) {
            try await CommandRunner.run(executable: URL(filePath: "/nonexistent-cuecan-helper"), arguments: [])
        }
    }
}
