// Copyright (c) 2026 Jelled Media, LLC.
// Source-available (CueCan Source-Available License, see LICENSE): not open source; no reuse in other products.

import AppKit
import ProjectKit
import RenderKit
import SwiftUI

/// One discoverable place for exports, take processing and preview preparation. Unknown-length stages
/// use a spinner; file percentages come from the renderer, without inventing a combined ETA.
struct BackgroundTasksButton: View {
    @Environment(AppModel.self) private var app

    private var count: Int { app.exports.activeCount + app.processing.activity.count + app.preparingPreviews.count + app.timingTranscripts.count + app.normalizingPreviews.count }
    private var hasProblem: Bool {
        !app.processing.problems.isEmpty || app.exports.entries.contains {
            if !$0.job.warnings.isEmpty { return true }
            if case .finished(.failed) = $0.job.phase { return true }
            return false
        }
    }

    var body: some View {
        @Bindable var app = app
        Button {
            app.showsBackgroundTasks.toggle()
        } label: {
            HStack(spacing: 5) {
                if count > 0 {
                    ProgressView().controlSize(.small).frame(width: 18, height: 18)
                } else {
                    Image(systemName: hasProblem ? "exclamationmark.circle" : "checklist")
                }
                if count > 0 { Text(count, format: .number).monospacedDigit() }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(.default) { app.showsBackgroundTasks.toggle() }
        .accessibilityLabel("Background tasks")
        .accessibilityValue(count == 0 ? (hasProblem ? "Needs attention" : "No tasks running") : "\(count) running or queued")
        .help("Background tasks")
        .popover(isPresented: $app.showsBackgroundTasks, arrowEdge: .bottom) { BackgroundTasksView() }
    }
}

struct BackgroundTasksView: View {
    @Environment(AppModel.self) private var app

    private var isEmpty: Bool {
        app.preparingPreviews.isEmpty && app.timingTranscripts.isEmpty && app.normalizingPreviews.isEmpty
            && app.processing.activity.isEmpty && app.processing.problems.isEmpty && app.exports.entries.isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Background tasks").font(.headline)
                Spacer()
                if app.exports.entries.contains(where: { !$0.isActive }) {
                    Button("Clear finished") { app.exports.clearFinished() }.controlSize(.small)
                }
            }
            .frame(minHeight: 22)
            if isEmpty {
                ContentUnavailableView("No tasks running", systemImage: "checkmark.circle")
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        waitingSection("Previews", app.preparingPreviews, detail: "Preparing preview…")
                        waitingSection("Loudness preview", app.normalizingPreviews, detail: "Preparing normalized sound…")
                        waitingSection("Transcript corrections", app.timingTranscripts, detail: "Timing corrected words…")
                        if !app.processing.activity.isEmpty || !app.processing.problems.isEmpty {
                            TaskSection("Processing") {
                                let working = app.processing.activity.keys.sorted { $0.path < $1.path }
                                let failed = app.processing.problems.keys.sorted { $0.path < $1.path }
                                ForEach(working, id: \.self) { url in
                                    TaskRow(tile: .spinner, title: url.lastPathComponent, isFirst: url == working.first) {
                                        TaskDetail(app.processing.activity[url] ?? "Processing…")
                                    } actions: {
                                        IconButton("Open take", systemImage: "arrow.right.circle") { open(url) }
                                    }
                                }
                                ForEach(failed, id: \.self) { url in
                                    TaskRow(tile: .problem, title: url.lastPathComponent, isFirst: working.isEmpty && url == failed.first) {
                                        TaskProblem(app.processing.problems[url] ?? "Processing failed")
                                    } actions: {
                                        IconButton("Open take", systemImage: "arrow.right.circle") { open(url) }
                                    }
                                }
                            }
                        }
                        if !app.exports.entries.isEmpty {
                            TaskSection("Exports", help: "Exports use the edit as it was when you pressed Export.") {
                                let listed = app.exports.listed
                                ForEach(listed) { entry in
                                    ExportActivityRow(entry: entry, center: app.exports, isFirst: entry.id == listed.first?.id)
                                }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .scrollIndicators(.hidden)
                .scrollBounceBehavior(.basedOnSize)
                .frame(maxHeight: 420)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .padding(.bottom, 8)
        .frame(width: 380)
    }

    /// Work with no measured fraction, listed by take: a spinner and what it is doing.
    @ViewBuilder
    private func waitingSection(_ name: String, _ takes: [UUID: String], detail: String) -> some View {
        if !takes.isEmpty {
            TaskSection(name) {
                let ids = takes.keys.sorted { $0.uuidString < $1.uuidString }
                ForEach(ids, id: \.self) { id in
                    TaskRow(tile: .spinner, title: takes[id] ?? "Take", isFirst: id == ids.first) {
                        TaskDetail(detail)
                    } actions: {
                        EmptyView()
                    }
                }
            }
        }
    }

    private func open(_ url: URL) {
        app.openProject = url
        app.showsBackgroundTasks = false
    }
}

/// A small heading over one kind of task.
private struct TaskSection<Rows: View>: View {
    let name: String
    let help: String?
    @ViewBuilder let rows: Rows

    init(_ name: String, help: String? = nil, @ViewBuilder rows: () -> Rows) {
        self.name = name
        self.help = help
        self.rows = rows()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(name)
                .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                .help(help ?? "")
                .padding(.top, 4)
            rows
        }
    }
}

/// What the square at the start of a row shows.
private enum TaskTile {
    case symbol(String), spinner, problem
}

/// One task: a square that says what kind it is, its name over a line or two of detail, and its actions.
/// Rows with one line of detail are all the same height.
private struct TaskRow<Details: View, Actions: View>: View {
    let tile: TaskTile
    let title: String
    let isFirst: Bool
    @ViewBuilder let details: Details
    @ViewBuilder let actions: Actions

    var body: some View {
        VStack(spacing: 0) {
            if !isFirst { Divider().padding(.leading, 42) }
            HStack(spacing: 10) {
                tileView
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).fontWeight(.semibold).lineLimit(1).truncationMode(.middle)
                    details
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 2) { actions }
            }
            .padding(.vertical, 8)
        }
        .accessibilityElement(children: .contain)
    }

    private var tileView: some View {
        let isProblem = if case .problem = tile { true } else { false }
        return RoundedRectangle(cornerRadius: 7)
            .fill(isProblem ? AnyShapeStyle(Color.red.opacity(0.15)) : AnyShapeStyle(.quaternary))
            .frame(width: 32, height: 32)
            .overlay {
                switch tile {
                case .symbol(let name): Image(systemName: name).foregroundStyle(.secondary)
                case .spinner: ProgressView().controlSize(.small)
                case .problem: Image(systemName: "exclamationmark.triangle").foregroundStyle(.red)
                }
            }
            .accessibilityHidden(true)
    }
}

/// A line of detail under a task's name.
private struct TaskDetail: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
    }
}

/// What went wrong, in place of a task's detail.
private struct TaskProblem: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text).font(.caption).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
    }
}

private struct IconButton: View {
    let label: String
    let systemImage: String
    let action: () -> Void

    init(_ label: String, systemImage: String, action: @escaping () -> Void) {
        self.label = label
        self.systemImage = systemImage
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 15))
                .frame(width: 24, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .foregroundStyle(.secondary)
        .help(label)
        .accessibilityLabel(label)
    }
}

private struct ExportActivityRow: View {
    let entry: ExportQueue.Entry
    let center: ExportCenter
    let isFirst: Bool

    private var files: [URL] { entry.job.rows.flatMap(\.files) }
    private var plan: ExportPlan? { center.plan(for: entry.id) }

    private var tile: TaskTile {
        if case .finished(.failed) = entry.job.phase { return .problem }
        if entry.items.contains(where: { if case .video = $0 { true } else { false } }) { return .symbol("film") }
        return .symbol("doc.text")
    }

    var body: some View {
        TaskRow(tile: tile, title: entry.title, isFirst: isFirst) {
            if case .finished(.failed(let message)) = entry.job.phase {
                TaskProblem(message)
            }
            let folder = plan.map { FileManager.default.displayName(atPath: $0.destination.path(percentEncoded: false)) }
            ForEach(Array(entry.lines(folder: folder).enumerated()), id: \.offset) { _, line in
                HStack(spacing: 8) {
                    Text(line.text).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 0)
                    if let trailing = line.trailing { Text(trailing).monospacedDigit() }
                }
                .font(.caption).foregroundStyle(.secondary)
                switch line.progress {
                case .fraction(let value): ProgressView(value: value).controlSize(.small).padding(.vertical, 2)
                case .indeterminate: ProgressView().progressViewStyle(.linear).controlSize(.small).padding(.vertical, 2)
                case nil: EmptyView()
                }
            }
            ForEach(entry.job.warnings, id: \.self) { warning in
                Text(warning).font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
        } actions: {
            if entry.isActive {
                IconButton(entry.job.phase == .setup ? "Cancel" : "Stop", systemImage: "xmark.circle") { center.stop(entry.id) }
                    .disabled(entry.job.phase == .stopping)
            } else if let plan {
                if let video = files.first(where: { $0.pathExtension == "mp4" }) {
                    IconButton("Open video", systemImage: "play.circle") { NSWorkspace.shared.open(video) }
                }
                IconButton("Show in Finder", systemImage: "magnifyingglass") {
                    NSWorkspace.shared.activateFileViewerSelecting(files.isEmpty ? [plan.destination] : files)
                }
            }
        }
        .help(plan?.destination.path(percentEncoded: false) ?? "")
    }
}
