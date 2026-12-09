// Copyright (c) 2026 Jelled Media, LLC.
// Source-available (CueCan Source-Available License, see LICENSE): not open source; no reuse in other products.

import Foundation

/// Every tool, in the order they're listed.
enum ToolCatalog {
    static let all: [any EditorTool] = [
        ListProjectsTool(),
        GetTranscriptTool(),
        GetEditTool(),
        SetVocabularyTool(),
        AddClipTool(),
        CutTool(),
        KeepTool(),
        NudgeCutTool(),
        SplitClipTool(),
        RemoveSilencesTool(),
        PlaceBrollTool(),
        SetLayoutTool(),
        FreezeScreenTool(),
        SetSpeedTool(),
        SetClipSoundTool(),
        SetSmoothJoinTool(),
        SetClipFramingTool(),
        SetCameraFramingTool(),
        SetLookTool(),
        SetCaptionsTool(),
        SetWordTextTool(),
        GetEditorStateTool(),
        GetScreenTimelineTool(),
        FindOnScreenTool(),
        PreviewFramesTool(),
        RenderTool(),
        ExportTimelineTool(),
        UndoTool(),
        GetDiagnosticsTool(),
    ]

    static func tool(named name: String) -> (any EditorTool)? {
        all.first { $0.name == name }
    }
}
