"""Writes the parity check's jobs files from the bake-off's Round 3 OpenF5 jobs.

    python make_jobs.py <round3 jobs.json> <work dir> <variant> [--steps N] [--same-noise] [--cuts c01 c04 ...]

Each job keeps Round 3's window, transcript and 300 ms span; its output goes to `<work>/<variant>/<cut>.wav`.
`--same-noise` points every job at `<work>/noise/<cut>.npy`, which `reference_f5.py --make-noise` writes.
"""

import argparse
import json
import os

parser = argparse.ArgumentParser()
parser.add_argument("source")
parser.add_argument("work")
parser.add_argument("variant")
parser.add_argument("--steps", type=int)
parser.add_argument("--same-noise", action="store_true")
parser.add_argument("--cuts", nargs="*", default=[])
args = parser.parse_args()

source = json.load(open(args.source))
folder = os.path.join(args.work, args.variant)
os.makedirs(folder, exist_ok=True)
os.makedirs(os.path.join(args.work, "noise"), exist_ok=True)
jobs = []
for job in source["jobs"]:
    if args.cuts and job["cut"] not in args.cuts:
        continue
    entry = {"id": job["cut"], "wav": job["wav"], "text": job["text"], "spanStart": job["spanStart"],
             "spanEnd": job["spanEnd"], "seed": 0, "out": os.path.join(folder, f"{job['cut']}.wav")}
    if args.same_noise:
        entry["noise"] = os.path.join(args.work, "noise", f"{job['cut']}.npy")
    jobs.append(entry)
out = {"jobs": jobs}
if args.steps:
    out["steps"] = args.steps
path = os.path.join(args.work, f"jobs-{args.variant}.json")
json.dump(out, open(path, "w"), indent=2)
print(path, len(jobs))
