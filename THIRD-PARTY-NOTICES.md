# Third-party notices

CueCan for Mac is licensed under the CueCan Source-Available License (see `LICENSE`). It builds on the work below. Each is under its own license, which stays with it.

## Code built into the app

| Project | Used for | License |
| --- | --- | --- |
| [FluidAudio](https://github.com/FluidInference/FluidAudio) | Speech to text on Core ML | Apache-2.0. Its own third-party licenses are in its `ThirdPartyLicenses` folder; CueCan builds only its `NemoTextProcessing` trait. |
| [Sparkle](https://github.com/sparkle-project/Sparkle) | Updates | MIT, with the further notices in its `LICENSE` file |
| [MCP Swift SDK](https://github.com/modelcontextprotocol/swift-sdk) | The `cuecan mcp` server | MIT, moving to Apache-2.0: see its `LICENSE` file |
| [EventSource](https://github.com/mattt/eventsource) | Used by the MCP SDK | MIT |
| [swift-nio](https://github.com/apple/swift-nio), [swift-log](https://github.com/apple/swift-log), [swift-collections](https://github.com/apple/swift-collections), [swift-atomics](https://github.com/apple/swift-atomics), [swift-system](https://github.com/apple/swift-system) | Used by the MCP SDK | Apache-2.0 |

The exact versions are in `Packages/CueCanKit/Package.resolved`.

## Code built into Smooth cut's helper

`Contents/Helpers/cuecan-ml` runs Smooth cut's model. It's built from `Packages/CueCanML`, apart from the rest of the app.

| Project | Used for | License |
| --- | --- | --- |
| [MLX](https://github.com/ml-explore/mlx) and [MLX Swift](https://github.com/ml-explore/mlx-swift) | Running the model on the Mac's GPU | MIT |
| [swift-numerics](https://github.com/apple/swift-numerics) | Used by MLX Swift | Apache-2.0 |
| [F5-TTS](https://github.com/SWivid/F5-TTS) | The model's design, followed in CueCan's own Swift code | MIT |
| [f5-tts-swift](https://github.com/lucasnewman/f5-tts-swift) | The MLX version of F5-TTS and Vocos that CueCan's code adapts | MIT |
| [Vocos](https://github.com/gemelo-ai/vocos) | Turning the model's output into sound, in CueCan's own Swift code | MIT |

The exact versions are in `Packages/CueCanML/Package.resolved`.

## Speech models

The app doesn't contain these. It downloads them from Hugging Face the first time they're needed, and they stay under their publishers' licenses.

| Model | Used for | Published by | License |
| --- | --- | --- | --- |
| [Parakeet TDT v3, as Core ML](https://huggingface.co/FluidInference/parakeet-tdt-0.6b-v3-coreml) | Transcription | FluidInference, from NVIDIA's model | [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/) |
| [Parakeet CTC 110M, as Core ML](https://huggingface.co/FluidInference/parakeet-ctc-110m-coreml) | Vocabulary | FluidInference, from NVIDIA's model | [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/) |
| [Nemotron 3.5 Transcribe Lite, as Core ML](https://huggingface.co/FluidInference/nemotron-3.5-transcribe-lite-coreml) | Word timing | FluidInference, from NVIDIA's model | [OpenMDW 1.1](https://openmdw.ai/license/1-1/), with the further notices in its `licenses` folder |

## Smooth cut's model

Smooth cut runs these weights on the Mac. How they reach the Mac isn't settled yet; until it is, the app looks for them in `~/Library/Application Support/CueCan/Models/smooth-cut-f5`, which `scripts/models/prepare-openf5-safetensors.py` fills from the published files.

| Model | Used for | Published by | License |
| --- | --- | --- | --- |
| [OpenF5-TTS Base](https://huggingface.co/mrfakename/OpenF5-TTS-Base), its EMA weights only | Smoothing the voice across a cut | mrfakename, trained on [Emilia-YODAS](https://huggingface.co/datasets/amphion/Emilia-Dataset) (CC BY 4.0) | Apache-2.0 |
| [Vocos, mel 24 kHz](https://huggingface.co/charactr/vocos-mel-24khz) | Turning the model's output into sound | charactr | MIT |

## In this repository, not in the app

| Item | License |
| --- | --- |
| `.agents/skills/swiftui-pro`, from [twostraws/swiftui-agent-skill](https://github.com/twostraws/swiftui-agent-skill) by Paul Hudson | MIT |
