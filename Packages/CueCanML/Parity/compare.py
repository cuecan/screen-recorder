"""Compares cuecan-ml's outputs with a reference, on the regenerated span.

    python compare.py <reference report.json> <reference jobs.json> <candidate jobs.json> [--label NAME]

For each job, on the span the mask covers (at 24 kHz, both outputs as written):
- `corr`: Pearson correlation of the samples;
- `snrDB`: the reference's energy over the difference's, in dB;
- `lsdDB`: log-spectral distance, the RMS over frames and bins of the difference of 20·log10 magnitudes
  (512-point frames, hop 128, Hann), over bins with energy in either signal;
- `outsideMaxAbs`: the largest sample difference outside the span (both go through the same vocoder, so
  this is the vocoder's own disagreement on real speech).

Samples only match when both runs start from the same noise. With different noise these say how far apart two
equally valid generations are, not which is right.
"""

import argparse
import json

import numpy as np
import soundfile as sf


def lsd(a, b, n=512, hop=128):
    window = np.hanning(n)
    frames = range(0, max(1, min(len(a), len(b)) - n), hop)
    fa = np.array([np.abs(np.fft.rfft(a[i:i + n] * window)) for i in frames])
    fb = np.array([np.abs(np.fft.rfft(b[i:i + n] * window)) for i in frames])
    floor = 1e-6 * max(fa.max(), fb.max())
    keep = (fa > floor) | (fb > floor)
    diff = 20 * np.log10(np.maximum(fa, floor)) - 20 * np.log10(np.maximum(fb, floor))
    return float(np.sqrt(np.mean(diff[keep] ** 2)))


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("reference_report")
    parser.add_argument("reference_jobs")
    parser.add_argument("candidate_jobs")
    parser.add_argument("--label", default="")
    args = parser.parse_args()
    report = {j["id"]: j for j in json.load(open(args.reference_report))["jobs"]}
    reference = {j["id"]: j for j in json.load(open(args.reference_jobs))["jobs"]}
    rows = []
    for job in json.load(open(args.candidate_jobs))["jobs"]:
        ref, rate = sf.read(reference[job["id"]]["out"], dtype="float64")
        out, _ = sf.read(job["out"], dtype="float64")
        n = min(len(ref), len(out))
        s, e = int(round(report[job["id"]]["maskStart"] * rate)), int(round(report[job["id"]]["maskEnd"] * rate))
        a, b = ref[s:e], out[s:e]
        outside = np.concatenate([np.abs(ref[:s] - out[:s]), np.abs(ref[e:n] - out[e:n])])
        rows.append({
            "id": job["id"], "lengths": [len(ref), len(out)],
            "corr": float(np.corrcoef(a, b)[0, 1]),
            "snrDB": float(10 * np.log10(np.sum(a ** 2) / max(np.sum((a - b) ** 2), 1e-30))),
            "lsdDB": lsd(a, b),
            "outsideMaxAbs": float(outside.max()) if len(outside) else 0.0,
        })
    for r in rows:
        print(f"{args.label:24} {r['id']}  corr {r['corr']:.4f}  snr {r['snrDB']:6.1f} dB  lsd {r['lsdDB']:5.2f} dB"
              f"  outside max |d| {r['outsideMaxAbs']:.2e}  lengths {r['lengths']}")
    keys = ["corr", "snrDB", "lsdDB"]
    print(f"{args.label:24} median " + "  ".join(f"{k} {np.median([r[k] for r in rows]):.4f}" for k in keys))
    print(json.dumps({"label": args.label, "rows": rows}))


if __name__ == "__main__":
    main()
