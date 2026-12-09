// Copyright (c) 2026 Jelled Media, LLC.
// Source-available (CueCan Source-Available License, see LICENSE): not open source; no reuse in other products.

import Foundation
import Testing
@testable import ProjectKit

struct ExportListLinesTests {
    private let file = URL(filePath: "/tmp/Export.mp4")

    @Test func aQueuedExportLeadsWithItsState() {
        var queue = ExportQueue()
        _ = queue.enqueue(title: "Intro", items: [.video(.vertical), .transcript])
        #expect(queue.entries[0].lines(folder: "Downloads") == [
            ExportJob.Line(text: "Queued · Short, 9:16"),
            ExportJob.Line(text: "Transcript, SRT and text"),
        ])
    }

    @Test func aRunningExportShowsEachOutputsProgressWithoutInventingOne() throws {
        var queue = ExportQueue()
        _ = queue.enqueue(title: "Intro", items: [.video(.landscape), .transcript, .handoff])
        let attemptStart = queue.startNext()
        let attempt = try #require(attemptStart)
        queue.update(.video(.landscape), progress: 0.37, for: attempt)
        #expect(queue.entries[0].lines(folder: nil) == [
            ExportJob.Line(text: "Video, 16:9", trailing: "37%", progress: .fraction(0.37)),
            ExportJob.Line(text: "Transcript, SRT and text", trailing: "Waiting"),
            ExportJob.Line(text: "Timeline, FCPXML, with the transcript", progress: .indeterminate),
        ])
        queue.prepare(.transcript, for: attempt)
        queue.complete(.handoff, files: [file], for: attempt)
        let lines = queue.entries[0].lines(folder: nil)
        #expect(lines[1] == ExportJob.Line(text: "Transcript, SRT and text", trailing: "Preparing…", progress: .indeterminate))
        #expect(lines[2] == ExportJob.Line(text: "Timeline, FCPXML, with the transcript", trailing: "Done"))
    }

    @Test func aFinishedExportEndsWithItsFolder() throws {
        var queue = ExportQueue()
        _ = queue.enqueue(title: "Intro", items: [.video(.landscape)])
        let attemptStart = queue.startNext()
        let attempt = try #require(attemptStart)
        queue.complete(.video(.landscape), files: [file], for: attempt)
        queue.finish(.success, for: attempt)
        #expect(queue.entries[0].lines(folder: "Downloads") == [ExportJob.Line(text: "Video, 16:9 · Downloads")])
        #expect(queue.entries[0].lines(folder: nil) == [ExportJob.Line(text: "Video, 16:9")])
    }

    @Test func aStoppedExportSaysWhichOutputsWereMade() throws {
        var queue = ExportQueue()
        let added = queue.enqueue(title: "Intro", items: [.video(.landscape), .transcript])
        let id = try #require(added)
        let attemptStart = queue.startNext()
        let attempt = try #require(attemptStart)
        queue.complete(.video(.landscape), files: [file], for: attempt)
        queue.stop(id)
        #expect(queue.entries[0].lines(folder: nil).first?.text == "Stopping · Video, 16:9")
        queue.finish(.cancelled, for: attempt)
        #expect(queue.entries[0].lines(folder: "Downloads") == [
            ExportJob.Line(text: "Stopped · Video, 16:9", trailing: "Done"),
            ExportJob.Line(text: "Transcript, SRT and text", trailing: "Not completed"),
        ])
    }

    @Test func aStoppedExportThatMadeNothingSaysSoOnce() throws {
        var queue = ExportQueue()
        let added = queue.enqueue(title: "Intro", items: [.video(.landscape), .transcript])
        let id = try #require(added)
        let started = queue.startNext()
        let attempt = try #require(started)
        queue.stop(id)
        queue.finish(.cancelled, for: attempt)
        #expect(queue.entries[0].lines(folder: "Downloads") == [
            ExportJob.Line(text: "Stopped · Video, 16:9"),
            ExportJob.Line(text: "Transcript, SRT and text"),
        ])
    }

    @Test func aFailedExportHasNoLinesSinceItsMessageTakesTheirPlace() throws {
        var queue = ExportQueue()
        _ = queue.enqueue(title: "Intro", items: [.video(.landscape)])
        let attemptStart = queue.startNext()
        let attempt = try #require(attemptStart)
        queue.finish(.failed("An export with this name already exists."), for: attempt)
        #expect(queue.entries[0].lines(folder: "Downloads").isEmpty)
    }

    @Test func unfinishedExportsComeFirstInRunOrderThenFinishedOnesNewestFirst() throws {
        var queue = ExportQueue()
        let names = ["First", "Second", "Third", "Fourth"]
        for name in names { _ = queue.enqueue(title: name, items: [.video(.landscape)]) }
        let firstStart = queue.startNext()
        let first = try #require(firstStart)
        queue.finish(.success, for: first)
        let secondStart = queue.startNext()
        let second = try #require(secondStart)
        queue.finish(.success, for: second)
        _ = queue.startNext()
        #expect(queue.listed.map(\.title) == ["Third", "Fourth", "Second", "First"])
    }
}
