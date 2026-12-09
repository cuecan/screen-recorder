// Copyright (c) 2026 Jelled Media, LLC.
// Source-available (CueCan Source-Available License, see LICENSE): not open source; no reuse in other products.

import AppKit
import ProjectKit
import SwiftUI

private struct EditorModelKey: FocusedValueKey {
    typealias Value = EditorModel
}

extension FocusedValues {
    var editorModel: EditorModel? {
        get { self[EditorModelKey.self] }
        set { self[EditorModelKey.self] = newValue }
    }
}

/// The same actions in the menu bar and beside the timeline. Editing remains available without
/// memorizing shortcuts or guessing which lane accepts a right-click.
struct EditorCommands: Commands {
    @FocusedValue(\.editorModel) private var model

    var body: some Commands {
        // The edit's own history, shared with an agent's changes, in place of the window's undo manager,
        // which knows nothing of it. While a text field has the keyboard, the items undo its typing instead.
        CommandGroup(replacing: .undoRedo) {
            Button("Undo") {
                if Self.typingHasTheKeyboard || model == nil { NSApp.sendAction(Selector(("undo:")), to: nil, from: nil) }
                else { model?.undo() }
            }
            .keyboardShortcut("z", modifiers: .command)
            .disabled(model.map { $0.history.isEmpty } ?? false)
            Button("Redo") {
                if Self.typingHasTheKeyboard || model == nil { NSApp.sendAction(Selector(("redo:")), to: nil, from: nil) }
                else { model?.redo() }
            }
            .keyboardShortcut("z", modifiers: [.command, .shift])
            .disabled(model.map { !$0.canRedo } ?? false)
        }
        CommandMenu("Timeline") {
            if let model {
                TimelineActions(model: model)
            } else {
                Button("Open a take to edit") {}.disabled(true)
            }
        }
    }
}

extension EditorCommands {
    /// Whether a field being typed in has the keyboard. The transcript is a text view too, but it can't be
    /// typed in, so Undo there is the edit's.
    fileprivate static var typingHasTheKeyboard: Bool {
        (NSApp.keyWindow?.firstResponder as? NSTextView)?.isEditable == true
    }
}

/// Commands for the current editor selection, in the menu bar and beside the timeline.
///
/// Each item shows its key, but `EditorKeys` does the work: its monitor takes the editor's keys before the
/// menu sees them, and leaves them alone while a text field or a sheet has the keyboard. A key that does
/// reach an item was meant for that field, so it goes on to it instead of editing the timeline.
struct TimelineActions: View {
    let model: EditorModel

    var body: some View {
        Group {
            item("Split at playhead", "b", .command) { model.blade(at: model.currentTime) }
            item("Delete selection", .delete, []) { model.deleteSelection() }
                .disabled(model.selection.isEmpty && model.markedRange == nil)
            Menu("Trim to playhead") {
                item("Trim start", "[", .option) { model.trimToPlayhead(.start) }
                item("Trim end", "]", .option) { model.trimToPlayhead(.end) }
            }
            if let clip = model.cutForCommand {
                SmoothCutButton(model: model, clip: clip)
            } else {
                Button(EditorModel.smoothCutTitle) {}
                    .disabled(true)
                    .help("Put the playhead on a cut, or select the clip after it.")
            }
            Divider()
            // The broad pass, without an agent: the selected clips, or the whole edit.
            Button(model.passScope == nil ? "Remove silences" : "Remove silences in selection") { model.removeSilences() }
            Divider()
            Button("Add overlay…") {
                model.pause()
                if let url = OverlayFiles.choose() { model.addOverlay(url) }
            }
            item("Hold screen", "h", .shift) { model.freezeSelection() }
                .disabled(model.selectedRange == nil && model.selectedClip == nil)
            Divider()
            item("Mark In", "i", []) { model.mark(in: true) }
            item("Mark Out", "o", []) { model.mark(in: false) }
            item("Clear In and Out", "x", .option) { model.clearMarks() }
                .disabled(model.markIn == nil && model.markOut == nil)
            if let marker = model.marker(near: model.currentTime, tolerance: 0.1) {
                item("Remove marker", "m", []) { model.removeMarker(marker.id) }
            } else {
                item("Add marker", "m", []) { model.toggleMarker() }
            }
            Divider()
            item("Fit timeline", "z", .shift) { model.fitRequest += 1 }
        }
        .disabled(model.timeline == nil)
    }

    private func item(_ title: String, _ key: KeyEquivalent, _ modifiers: EventModifiers, action: @escaping () -> Void) -> some View {
        Button(title) {
            if let event = NSApp.currentEvent, event.type == .keyDown,
               event.charactersIgnoringModifiers?.lowercased() == String(key.character) {
                NSApp.keyWindow?.firstResponder?.keyDown(with: event)
            } else {
                action()
            }
        }
        .keyboardShortcut(key, modifiers: modifiers)
    }
}

/// Smooths one cut, or plays it plain again, with a check beside it when it's smoothed.
struct SmoothCutButton: View {
    let model: EditorModel
    let clip: ClipID

    var body: some View {
        let isOn = model.isSmoothed(clip)
        let problem = isOn ? nil : model.smoothCutProblem(for: clip)
        Toggle(EditorModel.smoothCutTitle, isOn: Binding(get: { isOn }, set: { model.setSmoothCut($0, for: [clip], processing: model.processing) }))
            .disabled(problem != nil)
            .help(problem ?? "Blends your voice across the cut so mid-sentence edits sound natural.")
    }
}
