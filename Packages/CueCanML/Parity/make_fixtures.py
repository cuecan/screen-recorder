"""Writes the unit tests' fixtures from F5-TTS's own Python, in the bake-off's `f5` environment.

    python make_fixtures.py <Tests/CueCanMLTests/Fixtures> <base vocab.txt>

- `mel-input.f32`: 0.6 s of a fixed test signal at 24 kHz (tones and seeded noise), float32 little-endian.
- `mel-expected.f32`: F5's `MelSpec` (vocos) of it, `[frames][100]`, float32 little-endian.
- `mel-filters.f32`: torchaudio's mel filterbank as Vocos stores it, `[513][100]`.
- `tokens.json`: F5's `list_str_to_idx` on some transcripts, with the base vocabulary read by `get_tokenizer`.
"""

import json
import os
import sys

import numpy as np
import torch

from f5_tts.model.modules import MelSpec
from f5_tts.model.utils import get_tokenizer, list_str_to_idx

out, vocab_path = sys.argv[1], sys.argv[2]
os.makedirs(out, exist_ok=True)
rate = 24000
t = np.arange(int(0.6 * rate)) / rate
rng = np.random.default_rng(7)
signal = (0.3 * np.sin(2 * np.pi * 220 * t) + 0.1 * np.sin(2 * np.pi * 3100 * t + 0.5)
          + 0.02 * rng.standard_normal(len(t))).astype(np.float32)
signal.tofile(os.path.join(out, "mel-input.f32"))
mel = MelSpec(n_fft=1024, hop_length=256, win_length=1024, n_mel_channels=100, target_sample_rate=rate,
              mel_spec_type="vocos")(torch.from_numpy(signal).unsqueeze(0))
mel[0].T.contiguous().numpy().astype(np.float32).tofile(os.path.join(out, "mel-expected.f32"))
import torchaudio  # noqa: E402

fb = torchaudio.functional.melscale_fbanks(513, 0.0, rate / 2, 100, rate, norm=None, mel_scale="htk")
fb.numpy().astype(np.float32).tofile(os.path.join(out, "mel-filters.f32"))

vocab, size = get_tokenizer(vocab_path, "custom")
texts = ["So I'll go ahead, we're you know.", "Nematron uh 4-bit", "café, naïve — “quoted” ¿sí?", "日本語 and ✓ emoji 🎬",
         "tabs\tand\nnewlines", ""]
tokens = [list_str_to_idx([text], vocab)[0].tolist() if text else [] for text in texts]
json.dump({"vocabSize": size, "cases": [{"text": a, "tokens": b} for a, b in zip(texts, tokens)]},
          open(os.path.join(out, "tokens.json"), "w"), ensure_ascii=False, indent=1)
print("frames", mel.shape, "vocab", size)
