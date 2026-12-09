// Copyright (c) 2026 Jelled Media, LLC.
// Source-available (CueCan Source-Available License, see LICENSE): not open source; no reuse in other products.

import Foundation

/// A serial queue whose exports outlive the sheet or editor that requested them. Work is reserved
/// synchronously before the front end starts a task; late callbacks cannot release another export.
public struct ExportQueue: Sendable {
    public struct Entry: Identifiable, Equatable, Sendable {
        public let id: UUID
        public let title: String
        public fileprivate(set) var job = ExportJob()
        /// What the export makes, in the order it makes them.
        public let items: [ExportJob.Item]
        public var isActive: Bool {
            switch job.phase { case .setup, .running, .stopping: true; case .finished: false }
        }
        public var status: String { job.phase == .setup ? "Queued" : job.phase.title }

        /// What the list of background tasks shows under the export's name, one line per output.
        /// A failed export shows its message instead, so it has no lines. The state leads the first
        /// line, and a finished export's folder ends the last.
        public func lines(folder: String?) -> [ExportJob.Line] {
            switch job.phase {
            case .setup:
                return items.enumerated().map { index, item in
                    ExportJob.Line(text: index == 0 ? "Queued · \(item.label)" : item.label)
                }
            case .running:
                return job.rows.map { row in
                    let isHandoff = row.id == .handoff
                    let progress: ExportJob.Line.Progress? = switch row.state {
                    case .complete: nil
                    case .preparing: .indeterminate
                    case .waiting: isHandoff ? .indeterminate : nil
                    case .running(let value): isHandoff ? .indeterminate : .fraction(value)
                    }
                    let isDone = if case .complete = row.state { true } else { false }
                    return ExportJob.Line(text: row.label, trailing: isHandoff && !isDone ? nil : row.status, progress: progress)
                }
            case .stopping:
                return job.rows.enumerated().map { index, row in
                    ExportJob.Line(text: index == 0 ? "Stopping · \(row.label)" : row.label)
                }
            case .finished(.failed):
                return []
            case .finished(.cancelled):
                // Say which outputs were made only when some were and some weren't.
                let isPartial = job.rows.contains { !$0.files.isEmpty } && job.rows.contains { $0.files.isEmpty }
                return job.rows.enumerated().map { index, row in
                    ExportJob.Line(
                        text: index == 0 ? "Stopped · \(row.label)" : row.label,
                        trailing: isPartial ? (row.files.isEmpty ? "Not completed" : "Done") : nil
                    )
                }
            case .finished(.success):
                let last = job.rows.count - 1
                return job.rows.enumerated().map { index, row in
                    ExportJob.Line(
                        text: index == last ? [row.label, folder].compactMap(\.self).joined(separator: " · ") : row.label,
                        trailing: row.files.isEmpty ? "Not completed" : nil
                    )
                }
            }
        }
    }

    /// Exports still to finish in the order they run, then finished ones, newest first.
    public var listed: [Entry] { entries.filter(\.isActive) + entries.filter { !$0.isActive }.reversed() }

    public struct Attempt: Equatable, Sendable {
        public let entry: UUID
        public let token: UUID
    }

    public private(set) var entries: [Entry] = []
    public private(set) var active: Attempt?
    public init() {}

    @discardableResult
    public mutating func enqueue(title: String, items: [ExportJob.Item]) -> UUID? {
        guard !items.isEmpty else { return nil }
        let entry = Entry(id: UUID(), title: title, items: items)
        entries.append(entry)
        return entry.id
    }

    public mutating func startNext() -> Attempt? {
        guard active == nil, let index = entries.firstIndex(where: { $0.job.phase == .setup }),
              let token = entries[index].job.start(entries[index].items) else { return nil }
        let attempt = Attempt(entry: entries[index].id, token: token)
        active = attempt
        return attempt
    }

    public mutating func update(_ item: ExportJob.Item, progress: Double, for attempt: Attempt) {
        guard active == attempt, let index = index(attempt.entry) else { return }
        entries[index].job.update(item, progress: progress, attempt: attempt.token)
    }

    public mutating func prepare(_ item: ExportJob.Item, for attempt: Attempt) {
        guard active == attempt, let index = index(attempt.entry) else { return }
        entries[index].job.prepare(item, attempt: attempt.token)
    }

    public mutating func complete(_ item: ExportJob.Item, files: [URL], for attempt: Attempt) {
        guard active == attempt, let index = index(attempt.entry) else { return }
        entries[index].job.complete(item, files: files, attempt: attempt.token)
    }

    /// Only a running attempt may publish new outputs. Stopping and duplicate completion callbacks
    /// must not move files after cancellation or publish the same output twice.
    public func accepts(_ item: ExportJob.Item, for attempt: Attempt) -> Bool {
        guard active == attempt, let index = index(attempt.entry), entries[index].job.phase == .running,
              let row = entries[index].job.rows.first(where: { $0.id == item }) else { return false }
        if case .complete = row.state { return false }
        return true
    }

    /// Returns true only when an in-flight task must be cancelled. A queued export stops immediately.
    @discardableResult
    public mutating func stop(_ id: UUID, warnings: [String] = []) -> Bool {
        guard let index = index(id) else { return false }
        switch entries[index].job.phase {
        case .setup:
            if let token = entries[index].job.start(entries[index].items) {
                entries[index].job.finish(.cancelled, attempt: token, warnings: warnings)
            }
            return false
        case .running:
            entries[index].job.stop()
            return true
        case .stopping, .finished:
            return false
        }
    }

    public mutating func finish(_ outcome: ExportJob.Outcome, for attempt: Attempt, warnings: [String] = []) {
        guard active == attempt, let index = index(attempt.entry) else { return }
        entries[index].job.finish(outcome, attempt: attempt.token, warnings: warnings)
        active = nil
    }

    /// Completed files remain discoverable until the creator dismisses them, without clearing work.
    public mutating func clearFinished() { entries.removeAll { !$0.isActive } }

    private func index(_ id: UUID) -> Int? { entries.firstIndex { $0.id == id } }
}
