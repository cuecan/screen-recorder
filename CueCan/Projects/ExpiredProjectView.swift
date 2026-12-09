// Copyright (c) 2026 Jelled Media, LLC.
// Source-available (CueCan Source-Available License, see LICENSE): not open source; no reuse in other products.

import AppKit
import ProjectKit
import SwiftUI

/// Read-only preview and export screen shown in place of the editor once a beta build has expired
/// (docs/decisions.md, 98). Everything already recorded stays playable, exportable and openable in Finder.
struct ExpiredProjectView: View {
    let folder: ProjectFolder
    @Environment(AppModel.self) private var app
    @State private var model: EditorModel
    @State private var exporting = false
    @State private var editorActivityID = UUID()
    @State private var isVisible = false

    init(folder: ProjectFolder) {
        self.folder = folder
        _model = State(initialValue: EditorModel(folder: folder))
    }

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                PreviewPanels(model: model)
                    .padding(20)
                overlayStates
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(.quaternary.opacity(0.3))

            Divider()

            HStack(spacing: 12) {
                Button {
                    model.togglePlayback()
                } label: {
                    Image(systemName: model.isPlaying ? "pause.fill" : "play.fill")
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.borderless)
                .keyboardShortcut(.space, modifiers: [])
                .disabled(model.timeline == nil)
                .accessibilityLabel(model.isPlaying ? "Pause" : "Play")

                Slider(
                    value: Binding(
                        get: { min(model.currentTime, max(model.duration, 0.01)) },
                        set: { model.seek(to: $0) }
                    ),
                    in: 0 ... max(model.duration, 0.01)
                )
                .disabled(model.timeline == nil || model.duration <= 0)
                .accessibilityLabel("Playback position")

                Text("\(model.clock(model.currentTime)) / \(model.clock(model.duration))")
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .fixedSize()

                Button("Show in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([model.folder.url])
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(.background)
        }
        .navigationTitle(model.project?.title ?? model.folder.url.lastPathComponent)
        .navigationSubtitle(ExpiredBeta.title)
        .toolbar {
            ToolbarItem {
                Button("Export…", systemImage: "square.and.arrow.up") {
                    model.pause()
                    exporting = true
                }
                .disabled(model.timeline == nil)
            }
        }
        .sheet(isPresented: $exporting) { EditorExportSheet(model: model) }
        .task {
            model.processing = app.processing
            await model.watch()
        }
        .onAppear { isVisible = true; updateBackgroundActivity() }
        .onChange(of: model.isPreparing) {
            if isVisible { updateBackgroundActivity() }
        }
        .onDisappear {
            isVisible = false
            model.pause()
            app.preparingPreviews.removeValue(forKey: editorActivityID)
        }
    }

    private func updateBackgroundActivity() {
        let title = model.project?.title ?? model.folder.url.lastPathComponent
        if model.isPreparing { app.preparingPreviews[editorActivityID] = title }
        else { app.preparingPreviews.removeValue(forKey: editorActivityID) }
    }

    @ViewBuilder
    private var overlayStates: some View {
        if model.isPreparing, model.timeline == nil {
            ProgressView("Preparing preview…")
                .padding(20)
                .background(.regularMaterial, in: .rect(cornerRadius: 12))
        } else if let problem = model.previewProblem {
            ContentUnavailableView {
                Label("Preview unavailable", systemImage: "exclamationmark.triangle")
            } description: {
                Text(problem).textSelection(.enabled)
            } actions: {
                Button("Show project in Finder") { NSWorkspace.shared.activateFileViewerSelecting([model.folder.url]) }
                Button("Retry", action: model.retryPreview)
            }
            .padding(12)
            .background(.regularMaterial, in: .rect(cornerRadius: 12))
        } else if model.timeline == nil, model.edit?.main.isEmpty == true {
            ContentUnavailableView {
                Label("The timeline is empty", systemImage: "film")
            } description: {
                Text("This project has no clips left to export.")
            } actions: {
                Button("Show project in Finder") { NSWorkspace.shared.activateFileViewerSelecting([model.folder.url]) }
            }
            .padding(12)
            .background(.regularMaterial, in: .rect(cornerRadius: 12))
        }
    }
}
