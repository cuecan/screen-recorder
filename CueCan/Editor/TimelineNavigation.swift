// Copyright (c) 2026 Jelled Media, LLC.
// Source-available (CueCan Source-Available License, see LICENSE): not open source; no reuse in other products.

import ProjectKit
import SwiftUI

/// Isolates playback-clock observation from the expensive timeline content. A manual scroll suspends
/// playback following; explicit navigation or starting playback restores it.
struct TimelineNavigation: ViewModifier {
    let model: EditorModel
    let viewport: TimelineViewport
    let dragging: Bool
    let scroll: TimelineScrollState
    @Binding var position: ScrollPosition
    @State private var followsPlayback = true

    func body(content: Content) -> some View {
        content
            .onChange(of: model.zoom) { old, new in
                // A zoom with the wheel worked out its own offset, around the pointer.
                if let planned = scroll.plannedZoom {
                    scroll.plannedZoom = nil
                    if planned.zoom == new { return position.scrollTo(x: planned.offset) }
                }
                scroll.tracking.forget()
                move(to: viewport.offsetAfterZoom(from: old, to: new, playhead: model.currentTime, duration: model.duration))
            }
            .onChange(of: model.seekRequest) {
                follow()
                reveal(playing: false)
            }
            .onChange(of: model.duration) {
                move(to: viewport.clampedOffset(viewport.offset, duration: model.duration, zoom: model.zoom))
            }
            .onChange(of: model.isPlaying) { _, playing in
                if playing { follow(); reveal(playing: false) }
            }
            .onChange(of: model.currentTime) {
                if model.isPlaying, followsPlayback, !scroll.suspendsFollowing, !dragging { reveal(playing: true) }
            }
            .onScrollPhaseChange { _, phase in
                guard phase == .tracking || phase == .interacting else { return }
                scroll.tracking.forget()
                if followsPlayback { followsPlayback = false }
            }
    }

    private func follow() {
        followsPlayback = true
        scroll.suspendsFollowing = false
        scroll.tracking.forget()
    }

    private func reveal(playing: Bool) {
        move(to: viewport.offsetRevealing(model.currentTime, duration: model.duration, zoom: model.zoom, playing: playing))
    }

    private func move(to offset: Double) {
        guard abs(offset - viewport.offset) > 0.5 else { return }
        position.scrollTo(x: offset)
    }
}
