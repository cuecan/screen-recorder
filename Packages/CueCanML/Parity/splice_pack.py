"""Splices cuecan-ml's raw outputs into the cut the way the bake-off did, for listening. Run in the bake-off's
`dsp` environment.

    python splice_pack.py <bake-off scripts dir> <bake-off work dir> <round4 work dir> <pack dir> <variant> ...

Each variant's 24 kHz window goes through the bake-off's own `infill.splice_span`: resampled to 48 kHz (soxr
VHQ), lined up within ±5 ms and gain-matched on 200 ms of real audio each side, and crossfaded over 20 ms at
the span's edges. Writes `<pack>/<cut>/<variant>.wav` (48 kHz float) and `.json` (the splice's settings), and
copies the bake-off's `baseline.wav` and Round 3 `openf5-tts-seam-300ms.wav` (PyTorch) beside them.
"""

import json
import os
import shutil
import sys

scripts, work, round4, pack = sys.argv[1:5]
variants = sys.argv[5:]
sys.path.insert(0, scripts)
import common  # noqa: E402
import infill  # noqa: E402
import numpy as np  # noqa: E402
import soundfile as sf  # noqa: E402

cuts = {c["id"]: c for c in json.load(open(os.path.join(work, "cuts.json")))["cuts"]}
for variant in variants:
    jobs = json.load(open(os.path.join(round4, f"jobs-{variant}.json")))["jobs"]
    report = {j["id"]: j for j in json.load(open(os.path.join(round4, f"report-{variant}.json")))["jobs"]}
    for job in jobs:
        c = cuts[job["id"]]
        folder = os.path.join(pack, c["id"])
        os.makedirs(folder, exist_ok=True)
        for name in ("baseline", "openf5-tts-seam-300ms"):
            target = os.path.join(folder, f"{'torch-round3-seed0' if name.startswith('openf5') else name}.wav")
            if not os.path.exists(target):
                shutil.copyfile(os.path.join(work, c["id"], "post-voice", f"{name}.wav"), target)
        original = infill.joined_window(c, "post-voice", work)
        native, rate = sf.read(job["out"], dtype="float64")
        generated = common.resample(native, rate, common.SR)
        pad = len(original) + common.seconds_to_samples(1)  # as infill.splice does
        if len(generated) < pad:
            generated = np.concatenate([generated, np.zeros(pad - len(generated))])
        span = (report[job["id"]]["maskStart"], report[job["id"]]["maskEnd"])
        audio, info = infill.splice_span(original, generated, *span)
        common.write_wav(os.path.join(folder, f"{variant}.wav"), audio)
        info["netDriftMs"] = (len(audio) - len(original)) / common.SR * 1000
        json.dump(info, open(os.path.join(folder, f"{variant}.json"), "w"), indent=2, default=float)
        print(c["id"], variant, f"lag {info['lagSamples']} gain {info['gainDB']:+.1f} dB drift {info['netDriftMs']:+.1f} ms")
