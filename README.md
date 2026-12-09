<p align="center">
  <img src="docs/images/icon.png" width="128" height="128" alt="The CueCan icon">
</p>

<h1 align="center">CueCan for Mac</h1>

<p align="center">
  A native Mac screen recorder and transcript editor for Apple silicon.
</p>

<p align="center">
  <a href="https://cuecan.com"><b>Download</b></a>
  ·
  <a href="https://github.com/cuecan/screen-recorder/releases">Releases</a>
  ·
  <a href="https://github.com/cuecan/screen-recorder/discussions">Discussions</a>
</p>

<p align="center">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-Source--Available-blue" alt="License: Source-Available"></a>
  <img src="https://img.shields.io/badge/macOS-26%2B-black" alt="macOS 26 or later">
  <img src="https://img.shields.io/badge/Apple%20silicon-required-black" alt="Apple silicon required">
</p>

<p align="center">
  <img src="docs/images/editor.jpg" width="900" alt="The CueCan editor: a take with the screen and a camera card, its transcript, and the timeline">
</p>

Snap windows into a smaller 16:9 or 9:16 frame so your subject fills the video without zooming in post. CueCan records separate local tracks, cleans up and transcribes your voice on your Mac, and lets you cut mistakes straight from the transcript. Everything stays on your machine.

## Recording

- Record your screen and camera together, just your screen, or just your camera.
- Pick 16:9, 9:16, or both before you hit record. Drag windows into the frame to snap them edge to edge, and shrink the frame (1.5×, 2×, or 3×) so text and UI stay readable without zooming in post.
- Screen, camera, microphone, and system audio are recorded as separate files so nothing gets baked together.
- Calibrate your camera-to-mic lip sync once, and every recording lines up automatically.

## Editing

When a recording finishes, CueCan cleans up your mic audio and runs local speech-to-text with word-level timing.

- Delete mistakes and long pauses right from the transcript, or fix misheard words.
- Trim, split, and speed up clips on the timeline, or freeze the screen on a single frame while you keep talking.
- Switch layouts per clip: side by side, camera card over the screen, full camera, or full screen.
- Resize, move, and reshape the camera card, or zoom and pan the camera and screen.
- Adjust the background, padding, and corner radius across the video.
- Dial in voice cleanup and EQ presets, and turn on captions where you want them.
- Non-destructive edits with full undo. Your original recordings are never modified.

<table>
  <tr>
    <td valign="top" width="33%"><img src="docs/images/layout.jpg" alt="The Video inspector: a clip's layout and its camera card"><br><sub>Clip layout and camera card controls.</sub></td>
    <td valign="top" width="33%"><img src="docs/images/transcript.jpg" alt="The transcript, with cut words struck through and silences marked"><br><sub>Transcript editing with cut words and silences marked.</sub></td>
    <td valign="top" width="33%"><img src="docs/images/audio.jpg" alt="The Audio inspector: Cleanup and Voice, each with an amount"><br><sub>Voice cleanup and audio presets.</sub></td>
  </tr>
</table>

<p align="center">
  <img src="docs/images/timeline.jpg" alt="The timeline: clips over the voice's waveform, with the words under it">
</p>

## Exporting

- Export 1080p or 4K MP4 video with audio leveled for YouTube.
- Render both a 16:9 video and a 9:16 Short from the same take.
- Export SRT captions and a plain-text transcript.
- Hand off an FCPXML timeline to Final Cut Pro or DaVinci Resolve if you want to finish the edit there.

## Optional MCP server

CueCan bundles a local [MCP](https://modelcontextprotocol.io) server so an AI coding agent like Claude can inspect and edit the take you have open (for example, asking it to keep the last take of each line and trim out pauses). You don't need an agent to use CueCan; the app does everything on its own.

```sh
claude mcp add cuecan-mac -- /Applications/CueCan.app/Contents/Helpers/cuecan mcp
```

## Building from source

```sh
git clone https://github.com/cuecan/screen-recorder.git
cd screen-recorder
open CueCan.xcodeproj        # Xcode 27; select your own signing team, then Run
```

Debug builds work straight from Xcode. For Release builds (or Smooth cut), run `scripts/build-cuecan-ml.sh` first to build the MLX helper (requires Xcode's Metal Toolchain). Self-compiled builds have automatic updates turned off; pull and rebuild to update.

To run the package tests:

```sh
cd Packages/CueCanKit && swift test
```

Most of the logic lives in the Swift package at `Packages/CueCanKit`, with a thin SwiftUI app in `CueCan/`. See [`docs/architecture.md`](docs/architecture.md) for how the modules fit together, [`AGENTS.md`](AGENTS.md) for repository conventions, and [`CONTRIBUTING.md`](.github/CONTRIBUTING.md) for bug reports and feedback (we don't accept external pull requests right now).

## License

CueCan is [source-available](LICENSE). The code is public so you (or your agent) can inspect it and verify that your recordings and data never leave your Mac.

CueCan is currently in public beta. Official signed and notarized beta builds are free for everyone, including companies. Each beta build records and edits for 30 days from its release date (after that, existing projects stay playable and exportable), and beta updates are free.

Official binaries are a one-time purchase with no subscription (early supporter licenses are available on [cuecan.com](https://cuecan.com/#pricing)). Buying the binary skips the Xcode build setup, includes automatic updates, and directly supports ongoing development.

If you're a solo individual, you're always free to compile the source yourself and use it however you like, even on monetized channels. Companies and organizations (more than one person) need a paid license per seat at 1.0 even if compiling from source. Copying code into other products or redistributing compiled binaries isn't allowed.

Third-party libraries and speech models are listed in [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md). The CueCan name and app icon aren't covered by this license.
