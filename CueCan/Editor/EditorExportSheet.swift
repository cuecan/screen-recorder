// Copyright (c) 2026 Jelled Media, LLC.
// Source-available (CueCan Source-Available License, see LICENSE): not open source; no reuse in other products.

import AppKit
import ProjectKit
import RenderKit
import SwiftUI

/// Chooses what to export, its name and its folder before handing a frozen export to the app-owned queue.
/// Dismissing this setup sheet never cancels an export that has already started.
struct EditorExportSheet: View {
    let model: EditorModel
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    enum Kind: Hashable { case finished, handoff }
    @State private var kind = Kind.finished
    @State private var shapes: Set<OutputShape> = []
    @State private var transcript = true
    @State private var codec = ExportSettings.Codec.hevc
    @State private var fourK = false
    @State private var splitAtSilences = false
    @State private var destination = ExportPreferences.folder()
    @State private var name = ""
    @State private var inputs: RenderInputs?
    @State private var problem: String?
    @State private var starting = false
    @State private var preparation: Task<Void, Never>?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Export").font(.title3.weight(.semibold))
                Text("\(model.project?.title ?? "Take") · \(model.clock(model.duration))")
                    .foregroundStyle(.secondary).lineLimit(2)
            }
            // One column of labels and one of controls, so what to export, where it goes and the
            // action read top to bottom without the rows drifting apart.
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 12) {
                row("Export") {
                    Picker("Export", selection: $kind) {
                        Text("Finished video").tag(Kind.finished)
                        Text("For another editor").tag(Kind.handoff)
                    }
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
                }
                switch kind {
                case .finished: finishedRows
                case .handoff: handoffRows
                }
                Divider()
                row("Name") {
                    TextField("Export name", text: $name).textFieldStyle(.roundedBorder)
                    if !conflicts.isEmpty {
                        Text(conflictMessage).font(.caption).foregroundStyle(.red)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                row("Save to") {
                    Button { choose() } label: { Label(folderName, systemImage: "folder") }
                        .help(destination.path(percentEncoded: false))
                }
            }
            .disabled(starting)
            if let problem {
                Label(problem, systemImage: "exclamationmark.triangle")
                    .font(.callout).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                if inputs == nil && problem == nil {
                    ProgressView().controlSize(.small).help("Preparing export…")
                }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(starting ? "Preparing…" : "Export") { start() }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .disabled(starting || !canExport)
                    .help(app.betaHasEnded ? "Exports your saved edit." : "Uses the edit when you press Export. You can keep editing.")
            }
        }
        .padding(20)
        .frame(width: 440)
        .task {
            shapes = Set(model.outputs)
            name = ExportPlan.baseName(model.project?.title ?? "Export")
            do {
                let folder = model.folder
                inputs = try await Task.detached { try RenderInputs.load(folder) }.value
            } catch {
                AppLog.shared.error(.export, "couldn't read the project for export: \(error.localizedDescription)")
                problem = error.localizedDescription
            }
        }
        .onDisappear { preparation?.cancel() }
    }

    /// A label in the trailing-aligned first column, and its controls stacked in the second.
    private func row(_ label: String, help: String? = nil, @ViewBuilder content: () -> some View) -> some View {
        GridRow(alignment: .firstTextBaseline) {
            Text(label).foregroundStyle(.secondary).gridColumnAlignment(.trailing)
                .help(help ?? "")
            VStack(alignment: .leading, spacing: 6) { content() }
        }
    }

    @ViewBuilder
    private var finishedRows: some View {
        row("Include") {
            ForEach(model.outputs, id: \.self) { shape in
                Toggle(shape == .landscape ? "16:9 video" : "9:16 short", isOn: binding(shape))
            }
            Toggle("Transcript", isOn: $transcript).help("SRT and text")
        }
        Group {
            row("Size") {
                Picker("Size", selection: $fourK) {
                    Text("1080p").tag(false)
                    Text("4K").tag(true)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
                if fourK, let camera = smallestCamera, camera.height < 2160 {
                    Text("The camera will look softer.").font(.caption).foregroundStyle(.secondary)
                        .help("The camera was recorded smaller than 4K.")
                }
            }
            row("Codec", help: "Sound is levelled to −14 LUFS for YouTube.") {
                Picker("Codec", selection: $codec) {
                    ForEach(ExportSettings.Codec.allCases, id: \.self) { Text($0.displayName).tag($0) }
                }
                .pickerStyle(.menu).labelsHidden().fixedSize()
            }
        }
        .disabled(shapes.isEmpty)
        .help(shapes.isEmpty ? "Include a video to choose its size and codec." : "")
    }

    @ViewBuilder
    private var handoffRows: some View {
        row("Makes") {
            Text("A Final Cut or Resolve timeline")
            Text("With captions and a transcript. Backgrounds, corners and borders don’t carry over.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        row("") {
            Toggle("Split at silences", isOn: $splitAtSilences)
                .help("Cuts at every silence without removing anything")
        }
    }

    /// The folder as Finder names it; the full path is on hover.
    private var folderName: String {
        FileManager.default.displayName(atPath: destination.path(percentEncoded: false))
    }
    private var conflictMessage: String {
        guard let first = conflicts.first?.lastPathComponent else { return "" }
        return conflicts.count == 1
            ? "“\(first)” is already in \(folderName)."
            : "“\(first)” and \(conflicts.count - 1) more are already in \(folderName)."
    }

    private var operation: ExportPlan.Kind {
        kind == .finished
            ? .finished(outputs: OutputShape.allCases.filter { shapes.contains($0) }, transcript: transcript,
                        settings: ExportSettings(codec: codec, scale: fourK ? 2 : 1))
            : .handoff(splitAtSilences: splitAtSilences)
    }
    private var plan: ExportPlan? {
        inputs.map { ExportPlan(inputs: $0, destination: destination, kind: operation, name: name) }
    }
    private var conflicts: [URL] { plan.map { app.exports.conflicts(for: $0) } ?? [] }
    private var canExport: Bool {
        inputs != nil && !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && conflicts.isEmpty
            && (kind == .handoff || !shapes.isEmpty || transcript)
    }
    private var smallestCamera: (width: Int, height: Int)? {
        let used = Set(model.edit?.main.map(\.source) ?? [])
        return model.project?.sources.filter { used.contains($0.id) }.compactMap { $0.track(.camera)?.media.video }
            .min { $0.height < $1.height }.map { ($0.width, $0.height) }
    }
    private func binding(_ shape: OutputShape) -> Binding<Bool> {
        Binding { shapes.contains(shape) } set: { isOn in
            if isOn { shapes.insert(shape) } else { shapes.remove(shape) }
        }
    }
    private func choose() {
        let panel = NSOpenPanel()
        panel.title = "Choose export folder"
        panel.prompt = "Choose"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = destination
        if panel.runModal() == .OK, let folder = panel.url {
            destination = folder
            ExportPreferences.remember(folder)
        }
    }
    private func start() {
        guard canExport else { return }
        let folder = model.folder
        let destination = destination
        let operation = operation
        let name = name
        starting = true
        problem = nil
        preparation = Task {
            do {
                // Snapshot off the main actor at Export, so later agent edits cannot change queued work.
                let inputs = try await Task.detached(priority: .userInitiated) { try RenderInputs.load(folder) }.value
                try Task.checkCancellation()
                try app.exports.enqueue(ExportPlan(inputs: inputs, destination: destination, kind: operation, name: name))
                ExportPreferences.remember(destination)
                dismiss()
                app.showsBackgroundTasks = true
            } catch is CancellationError {
                starting = false
            } catch {
                AppLog.shared.error(.export, "export couldn't start: \(error.localizedDescription)")
                problem = error.localizedDescription
                starting = false
            }
        }
    }
}
