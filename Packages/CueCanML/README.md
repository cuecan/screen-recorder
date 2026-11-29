# CueCanML

`cuecan-ml`, the helper that runs Smooth cut's speech infilling. It regenerates a short span of a voice
recording across a cut from the real audio on both sides and the transcript, with F5-TTS v1 Base on MLX, then
turns the mel frames back into a waveform with Vocos.

It's its own package and its own process so that CueCanKit, the `cuecan` helper and the app never link MLX.
It depends on `mlx-swift` only, and not on CueCanKit. It reads and writes only the files it's given, and
never uses the network. `cuecan` runs it as a subprocess.

## Commands

```sh
cuecan-ml inspect-model --model <dir> [--default-vocos <dir>] [--machine]
cuecan-ml smooth-join --model <dir> --jobs <jobs.json> --report <report.json> [--default-vocos <dir>] [--steps N] [--machine]
cuecan-ml quantize --model <dir> --out <dir> --bits 8|4 [--group-size 64] [--default-vocos <dir>]
```

- **`inspect-model`** checks a model folder from the safetensors headers alone, without loading a weight, and
  reports whether it's readable, its weights version, layout, type, quantization, vocabulary size and sampling
  defaults. With `--machine` it prints one JSON object and exits 0 either way; an unreadable folder gives a
  `reason` in a sentence a creator can read.
- **`smooth-join`** runs a jobs file. Each job names a 24 kHz mono WAV window, its whole transcript, a span in
  seconds, a seed and an output path. The span's mel frames are zeroed and regenerated with classifier-free
  guidance and sway-sampled Euler steps, exactly as F5-TTS's `CFM.sample(edit_mask=…)`; the whole window comes
  back through Vocos as a 24 kHz float WAV. With `--machine`, stdout is JSON Lines: `loaded`, one `job` per
  finished job, then `done` (or `failed`). A failed job doesn't stop the others. Settings come from `--steps`,
  then the jobs file, then `manifest.json`, then 32 steps, guidance 2, sway −1.
- **`quantize`** writes a copy of a folder with the transformer blocks' linear layers quantized (affine, MLX).

## Model folders

| File | |
| --- | --- |
| `model.safetensors` | F5-TTS v1 Base weights: a raw PyTorch checkpoint (`ema_model.` / `transformer.` prefixes, `[out, in, kernel]` convolutions), or MLX-layout and quantized weights as `quantize` writes them. FP16, BF16 or FP32. |
| `vocab.txt` | The character table. Without it, F5-TTS v1 Base's standard table, built in. |
| `vocos.safetensors`, `vocos_config.yaml` | Vocos `charactr/vocos-mel-24khz`. Without them, `--default-vocos`. |
| `manifest.json` | Optional: `weightsVersion`, `steps`, `cfgStrength`, `swayCoef`, `seamSeconds`, sources and checksums. |

The weights version is the manifest's, or else a SHA-256 over the model file, the character table and the
quantization mode. `scripts/models/prepare-openf5-safetensors.py` makes the default folder from
OpenF5-TTS-Base's EMA weights.

## Building and testing

SwiftPM's default build system doesn't compile MLX's Metal shaders here (its `metal` shim reports the Metal
Toolchain missing while `xcodebuild` finds it), so:

```sh
scripts/build-cuecan-ml.sh            # build/cuecan-ml/cuecan-ml and build/cuecan-ml/mlx.metallib
swift test --package-path Packages/CueCanML --build-system native
```

MLX looks for `mlx.metallib` beside the executable, so the two always travel together. A SwiftPM-built
binary has no metallib; point it at one with `CUECAN_ML_METALLIB`.

The tests that need no GPU always run: the mel front end and filterbank against torchaudio, the tokenizer
against F5's `list_str_to_idx`, weight names and layouts, checkpoint checks, every `inspect-model` refusal,
WAV reading and writing. The ones that load weights run when `CUECAN_ML_WEIGHTS` (a model folder) and
`CUECAN_ML_METALLIB` are set; with FP32 weights and `CUECAN_ML_PARITY_WORK`, one also checks the output
against PyTorch's given the same noise. `Parity/` has the scripts that measure that.

## Credits

The DiT and the sampling follow F5-TTS (MIT, SWivid/F5-TTS); the vocoder follows Vocos (MIT, gemelo-ai/vocos);
the MLX idioms follow f5-tts-swift (MIT, lucasnewman/f5-tts-swift). The built-in character table is F5-TTS's
`data/Emilia_ZH_EN_pinyin/vocab.txt`.
