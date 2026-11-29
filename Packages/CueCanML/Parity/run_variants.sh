#!/bin/zsh
# Runs cuecan-ml on each parity jobs file, one process per variant so each load is cold.
#   run_variants.sh <cuecan-ml> <work dir> <models dir> <variant>=<model folder name> ...
# Writes report-<variant>.json and time-<variant>.txt (`/usr/bin/time -l`) into the work folder.
set -eu
BIN=$1 WORK=$2 MODELS=$3
shift 3
for pair in "$@"; do
  variant=${pair%%=*} model=${pair#*=}
  /usr/bin/time -l "$BIN" smooth-join --model "$MODELS/$model" --jobs "$WORK/jobs-$variant.json" \
    --report "$WORK/report-$variant.json" 2>"$WORK/time-$variant.txt"
  python3 - "$WORK/report-$variant.json" "$variant" "$WORK/time-$variant.txt" <<'PY'
import json, re, sys
r = json.load(open(sys.argv[1]))
t = open(sys.argv[3]).read()
real = re.search(r"([\d.]+) real", t)
jobs = " ".join(f"{j['seconds']:.2f}" if j["ok"] else "FAIL " + j["error"] for j in r["jobs"])
print(f"{sys.argv[2]:22} process {real.group(1) if real else '?'} s  load {r['loadSeconds']:.2f}  jobs {jobs}"
      f"  rss {r['peakRssMB']:.0f} MiB  gpu {r['peakGPUMemoryMB']:.0f} MiB")
PY
done
