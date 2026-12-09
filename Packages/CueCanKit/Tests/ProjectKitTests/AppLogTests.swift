// Copyright (c) 2026 Jelled Media, LLC.
// Source-available (CueCan Source-Available License, see LICENSE): not open source; no reuse in other products.

import Foundation
import Testing
@testable import ProjectKit

@Suite struct AppLogTests {
    private func tempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appending(path: "cuecan-applog-\(UUID())", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test func writesScrubbedSingleLineEntriesAndReadsTail() throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let log = AppLog(directory: dir, maxBytes: 64_000, processName: "app", mirrorsToOSLog: false)
        let samplePath = FileManager.default.homeDirectoryForCurrentUser.appending(path: "Movies/CueCan").path(percentEncoded: false)
        let fixed = try Date("2026-11-28T17:00:00Z", strategy: .iso8601)

        log.write(level: .info, category: .recording, message: "started in \(samplePath)\nsecond line", at: fixed)
        log.error(.export, "failed with code 42")

        let lines = log.recentLines(limit: 10)
        #expect(lines.count == 2)
        #expect(lines[0] == "2026-11-28T17:00:00Z [app] [recording] [info] started in ~/Movies/CueCan second line")
        #expect(lines[1].contains("[app] [export] [error] failed with code 42"))
        #expect(log.recentLines(limit: 1).count == 1)
        #expect(log.recentLines(limit: 1)[0] == lines[1])
    }

    @Test func rotatesWhenMaxBytesExceededAndReadsAcrossBothFiles() throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let log = AppLog(directory: dir, maxBytes: 1024, processName: "cuecan", mirrorsToOSLog: false)

        for i in 1...30 {
            log.notice(.processing, "event-\(i) " + String(repeating: "x", count: 40))
        }

        let activeURL = try #require(log.activeFileURL)
        let previousURL = try #require(log.previousFileURL)
        #expect(FileManager.default.fileExists(atPath: activeURL.path(percentEncoded: false)))
        #expect(FileManager.default.fileExists(atPath: previousURL.path(percentEncoded: false)))

        let recent = log.recentLines(limit: 25)
        #expect(recent.count >= 15)
        #expect(recent.last?.contains("event-30") == true)
    }

    @Test func scrubReplacesHomePathAndFlattensNewlines() {
        #expect(AppLog.scrub("/Users/alice/Movies/Take\nline 2", homePath: "/Users/alice") == "~/Movies/Take line 2")
        #expect(AppLog.scrub("/Users/alice/test", homePath: "/Users/alice/") == "~/test")
    }

    @Test func aRunThatNeverQuitIsToldApartFromOneThatDid() throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let log = AppLog(directory: dir, processName: "app", mirrorsToOSLog: false)
        #expect(!AppLog.lastRunEndedUnexpectedly(in: log.recentLines(limit: 100)))

        log.launched("CueCan 1.0 (1)")
        log.warning(.recording, "shown: The mic disappeared.")
        #expect(AppLog.lastRunEndedUnexpectedly(in: log.recentLines(limit: 100)))

        log.quit()
        #expect(!AppLog.lastRunEndedUnexpectedly(in: log.recentLines(limit: 100)))

        // Only the newest launch counts, and the helper's lines never stand in for the app's.
        log.launched("CueCan 1.0 (1)")
        AppLog(directory: dir, processName: "cuecan", mirrorsToOSLog: false).info(.app, AppLog.quitMark)
        #expect(AppLog.lastRunEndedUnexpectedly(in: log.recentLines(limit: 100)))
    }
}
