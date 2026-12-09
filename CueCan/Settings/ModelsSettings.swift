// Copyright (c) 2026 Jelled Media, LLC.
// Source-available (CueCan Source-Available License, see LICENSE): not open source; no reuse in other products.

import AppKit
import Combine
import Observation
import ProjectKit
import SwiftUI

extension Notification.Name {
    /// The Smooth cut weights in use changed, so open editors make their smoothed cuts' seams again.
    static let smoothCutModelChanged = Notification.Name("CueCanSmoothCutModelChanged")
}

/// Every model CueCan runs on this Mac, as the bundled helper reports it (docs/decisions.md, 103). The app
/// loads no model itself, so it asks `cuecan --machine models list`, which also has `cuecan-ml` check the
/// Smooth cut weights.
@Observable
final class LocalModelsModel {
    enum State: Equatable {
        case checking
        case listed([LocalModel])
        case failed(String)
    }

    private(set) var state = State.checking
    @ObservationIgnored private var work: Task<Void, Never>?

    /// Asks again. A check already under way is replaced.
    func refresh() {
        work?.cancel()
        if case .failed = state { state = .checking }
        work = Task {
            let result = await Self.list()
            guard !Task.isCancelled else { return }
            state = result
        }
    }

    nonisolated private static func list() async -> State {
        do {
            let output = try await CommandRunner.run(executable: ProcessingCenter.cli, arguments: ["--machine", "models", "list"])
            guard case .models(let models) = try HelperMessage.result(in: output) else { return .failed("The helper didn't list the models.") }
            return .listed(models)
        } catch {
            AppLog.shared.error(.models, "couldn't list the models: \(error.localizedDescription)")
            return .failed("Couldn't check the models: \(error.localizedDescription)")
        }
    }

    /// The Smooth cut weights folder the creator chose, or nil for CueCan's own. The helper reads it too.
    static var chosenSmoothCutFolder: String? {
        get { UserDefaults.standard.string(forKey: SmoothCutModelSetting.defaultsKey) }
        set {
            if let newValue { UserDefaults.standard.set(newValue, forKey: SmoothCutModelSetting.defaultsKey) }
            else { UserDefaults.standard.removeObject(forKey: SmoothCutModelSetting.defaultsKey) }
        }
    }
}

struct ModelsSettings: View {
    @Environment(AppModel.self) private var app
    @State private var models = LocalModelsModel()

    var body: some View {
        Form {
            switch models.state {
            case .checking:
                Section { ProgressView().controlSize(.small).frame(maxWidth: .infinity) }
            case .failed(let message):
                Section {
                    LabeledContent {
                        Button("Try Again") { models.refresh() }
                    } label: {
                        Text(message).foregroundStyle(.secondary)
                    }
                }
            case .listed(let list):
                Section {
                    ForEach(list) { model in
                        LocalModelRow(model: model)
                        if model.id == "smooth-cut" { SmoothCutWeightsRow(model: model, chose: chose) }
                    }
                } footer: {
                    if list.contains(where: { $0.runtime == .coreML && $0.state != .readable }) { speechModelsDownload }
                }
            }
        }
        .formStyle(.grouped)
        // Checked when the tab opens and whenever CueCan comes back to the front, such as after moving a
        // model's folder in Finder, so there's no button to remember. The list stays up while it checks.
        .onAppear { models.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in models.refresh() }
        .onChange(of: app.speechModels.state) { _, state in
            if state == .downloaded { models.refresh() }
        }
    }

    /// The speech models' download, as the first-run setup offers it.
    @ViewBuilder private var speechModelsDownload: some View {
        HStack {
            switch app.speechModels.state {
            case .downloading(let fraction):
                ProgressView(value: fraction).frame(maxWidth: 200)
            case .failed(let reason):
                Text(reason).foregroundStyle(.red)
                Button("Try Again") { app.speechModels.download() }
            default:
                Button("Download Speech Models") { app.speechModels.download() }
            }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
    }

    /// After the weights change: check them again, and have open editors make their seams with them.
    private func chose() {
        models.refresh()
        NotificationCenter.default.post(name: .smoothCutModelChanged, object: nil)
    }
}

/// One model: its name, what it's for and how it runs, where it is, and whether it can be read.
private struct LocalModelRow: View {
    let model: LocalModel

    var body: some View {
        LabeledContent {
            HStack {
                status
                Button("Show") { reveal() }
                    .disabled(model.path == nil)
            }
        } label: {
            Text(model.name)
            if case .unreadable(let reason) = model.state {
                Text(reason).foregroundStyle(.red)
            } else {
                Text("\(model.role) · \(model.runtime == .mlx ? "MLX" : "Core ML")")
            }
            if let path = model.path {
                Text((path as NSString).abbreviatingWithTildeInPath)
                    .font(.caption.monospaced())
                    .foregroundStyle(.tertiary)
                    .textSelection(.enabled)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var status: some View {
        let (text, color): (String, Color) = switch model.state {
        case .readable: ("Readable", .green)
        case .missing: ("Missing", .orange)
        case .unreadable: ("Unreadable", .red)
        }
        return Text(text).foregroundStyle(color)
    }

    /// Finder at the model's folder, or at the folder it would be in when it's missing.
    private func reveal() {
        guard let path = model.path else { return }
        var url = URL(filePath: path)
        while !FileManager.default.fileExists(atPath: url.path(percentEncoded: false)), url.pathComponents.count > 1 {
            url.deleteLastPathComponent()
        }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }
}

/// Choosing other F5-TTS v1 Base weights for Smooth cut, or going back to CueCan's own.
private struct SmoothCutWeightsRow: View {
    let model: LocalModel
    let chose: () -> Void

    var body: some View {
        LabeledContent {
            HStack {
                if model.isCustom {
                    Button("Use Default") {
                        LocalModelsModel.chosenSmoothCutFolder = nil
                        chose()
                    }
                }
                Button("Choose Folder…") { choose() }
            }
        } label: {
            Text("Smooth cut weights")
            Text(model.isCustom ? "A folder you chose." : "CueCan’s own.")
        }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.message = "Choose a folder with model.safetensors."
        panel.prompt = "Use Folder"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        LocalModelsModel.chosenSmoothCutFolder = url.path(percentEncoded: false)
        chose()
    }
}

#if DEBUG
#Preview("Models") {
    let home = NSHomeDirectory()
    Form {
        Section {
            LocalModelRow(model: LocalModel(id: "parakeet-tdt-v3", name: "Parakeet TDT v3", role: "Transcribes", runtime: .coreML,
                                            path: home + "/Library/Application Support/FluidAudio/Models/parakeet-tdt-0.6b-v3", state: .readable))
            LocalModelRow(model: LocalModel(id: "nemotron-timing", name: "Nemotron 3.5 timing head", role: "Times each word", runtime: .coreML,
                                            path: home + "/Library/Application Support/CueCan/Models/nemotron-timing-p4-1", state: .missing))
            let smooth = LocalModel(id: "smooth-cut", name: "Smooth cut", role: "Smooths the voice across a cut", runtime: .mlx,
                                    path: home + "/Weights/my-f5", isCustom: true, state: .unreadable("The folder has no model.safetensors."))
            LocalModelRow(model: smooth)
            SmoothCutWeightsRow(model: smooth, chose: {})
        }
    }
    .formStyle(.grouped)
    .frame(width: 560)
}
#endif
