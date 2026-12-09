// Copyright (c) 2026 Jelled Media, LLC.
// Source-available (CueCan Source-Available License, see LICENSE): not open source; no reuse in other products.

import Foundation
import Testing
@testable import ProjectKit

@Suite struct DiagnosticsReportTests {
    private func tempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appending(path: "cuecan-diag-\(UUID())", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test func collectsProjectTracksAndLogsWithoutLeakingTitleOrHomePath() throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let log = AppLog(directory: dir.appending(path: "logs"), processName: "app", mirrorsToOSLog: false)
        log.warning(.processing, "words keep Parakeet's times: timing model missing")

        let folder = try ProjectFolder.create(at: dir.appending(path: "Secret Client Video"), title: "Secret Client Video")
        let trackURL = folder.url(for: .recordings).appending(path: "screen.mov")
        try Data("stub".utf8).write(to: trackURL)

        try folder.updateProject { project in
            var source = project.addSource(
                name: "Screen recording 10:00",
                origin: .recorded,
                tracks: [
                    SourceTrack(
                        kind: .screen,
                        file: .inProject("recordings/screen.mov"),
                        startOffset: 0,
                        media: MediaInfo(duration: 12.5, video: .init(width: 1920, height: 1080, frameRate: 59.8, captureRate: 60, codec: "hvc1"))
                    ),
                ]
            )
            source.lipSync = 0.085
            project.sources[0] = source
        }

        let report = DiagnosticsReport.collect(
            projectURL: folder.url,
            speechModels: .init(parakeet: true, vocabulary: true, wordTiming: false),
            log: log,
            logLines: 20
        )

        #expect(report.project?.loadError == nil)
        #expect(report.project?.projectFormatVersion == Project.currentFormatVersion)
        #expect(report.project?.editFormatVersion == Edit.currentFormatVersion)
        #expect(report.project?.sources.count == 1)
        #expect(report.project?.sources[0].lipSyncMs == 85)
        #expect(report.project?.sources[0].tracks.first?.fileExists == true)
        #expect(report.recentLogs.count == 1)

        let md = report.markdown
        #expect(!md.contains("Secret Client Video"))
        #expect(md.contains("wordTiming=missing"))
        #expect(md.contains("1920x1080"))
        #expect(md.contains("words keep Parakeet's times"))
    }

    @Test func reportsUnreadableOldFormatProjectWithoutCrashing() throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let projectDir = dir.appending(path: "OldTake")
        try FileManager.default.createDirectory(at: projectDir, withIntermediateDirectories: true)
        try Data(#"{"formatVersion": 1}"#.utf8).write(to: projectDir.appending(path: "project.json"))
        try Data(#"{"formatVersion": 2}"#.utf8).write(to: projectDir.appending(path: "edit.json"))
        try Data("{}".utf8).write(to: projectDir.appending(path: ".pending-mutation.json"))

        let log = AppLog(directory: dir.appending(path: "logs"), processName: "cuecan", mirrorsToOSLog: false)
        let report = DiagnosticsReport.collect(projectURL: projectDir, log: log)

        #expect(report.project?.projectFormatVersion == 1)
        #expect(report.project?.editFormatVersion == 2)
        #expect(report.project?.hasPendingMutation == true)
        #expect(report.project?.loadError != nil)
        #expect(report.markdown.contains("Load error"))
        #expect(report.markdown.contains("Pending mutation"))
    }

    @Test func aHalfSavedChangeIsReportedAndLeftAlone() throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let folder = try ProjectFolder.create(at: dir.appending(path: "Take"), title: "Take")
        let pending = folder.url.appending(path: ProjectFolder.pendingMutationFileName)
        let unfinished = Data("not a change this version can finish".utf8)
        try unfinished.write(to: pending)
        let files = try FileManager.default.contentsOfDirectory(atPath: folder.url.path(percentEncoded: false)).sorted()

        let log = AppLog(directory: dir.appending(path: "logs"), processName: "cuecan", mirrorsToOSLog: false)
        let report = DiagnosticsReport.collect(projectURL: folder.url, log: log)

        #expect(report.project?.hasPendingMutation == true)
        #expect(report.project?.loadError == nil)
        #expect(report.project?.projectFormatVersion == Project.currentFormatVersion)
        #expect(try Data(contentsOf: pending) == unfinished)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.url.path(percentEncoded: false)).sorted() == files)
    }

    @Test func crashReportsAreListedByNameNewestFirst() throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let reports = dir.appending(path: "DiagnosticReports", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: reports, withIntermediateDirectories: true)
        let day = try Date("2026-11-01T00:00:00Z", strategy: .iso8601)
        for (offset, name) in ["CueCan-old.ips", "cuecan-helper.ips", "Other-app.ips", "CueCan-new.ips"].enumerated() {
            let file = reports.appending(path: name)
            try Data("not read".utf8).write(to: file)
            try FileManager.default.setAttributes([.modificationDate: day.addingTimeInterval(Double(offset) * 3600)], ofItemAtPath: file.path(percentEncoded: false))
        }

        #expect(DiagnosticsReport.crashReportNames(in: reports) == ["CueCan-new.ips", "cuecan-helper.ips", "CueCan-old.ips"])
        #expect(DiagnosticsReport.crashReportNames(in: reports, limit: 1) == ["CueCan-new.ips"])
        #expect(DiagnosticsReport.crashReportNames(in: dir.appending(path: "missing")).isEmpty)

        let log = AppLog(directory: dir.appending(path: "logs"), processName: "app", mirrorsToOSLog: false)
        let report = DiagnosticsReport.collect(log: log, crashReports: reports)
        #expect(report.markdown.contains("- `CueCan-new.ips`"))
        #expect(!report.markdown.contains("Other-app"))
        #expect(!DiagnosticsReport.collect(log: log, crashReports: dir.appending(path: "missing")).markdown.contains("Crash reports"))
    }
}
