#!/bin/zsh
# Every comparison in the Round 4 findings: same-noise runs against PyTorch FP32 with that noise, and seeded
# runs against the bake-off's own Round 3 OpenF5 outputs (PyTorch, seed 0, different noise).
#   compare_all.sh <python> <work dir> <round 3 jobs.json> <round 3 report.json>
set -eu
PY=$1 WORK=$2 R3JOBS=$3 R3REPORT=$4
HERE=${0:A:h}
for v in mlx-fp32-samenoise mlx-fp16-samenoise mlx-q8-samenoise mlx-q4-samenoise; do
  $PY $HERE/compare.py $WORK/report-torch-fp32-samenoise.json $WORK/jobs-torch-fp32-samenoise.json \
    $WORK/jobs-$v.json --label $v | grep -v '^{'
done
# Round 3's jobs are keyed by "<cut>/post-voice/seam-300ms"; key them by cut for compare.py.
$PY - $R3JOBS $R3REPORT $WORK <<'PYEOF'
import json, sys
jobs, report, work = sys.argv[1:4]
j = json.load(open(jobs)); r = json.load(open(report))
for x in j["jobs"]: x["id"] = x["cut"]
for x in r["jobs"]: x["id"] = x["id"].split("/")[0]
json.dump(j, open(f"{work}/jobs-torch-round3.json", "w")); json.dump(r, open(f"{work}/report-torch-round3.json", "w"))
PYEOF
for v in mlx-fp32-32 mlx-fp16-32 mlx-fp16-16 mlx-q8-32 mlx-q8-16 mlx-q4-32; do
  $PY $HERE/compare.py $WORK/report-torch-round3.json $WORK/jobs-torch-round3.json $WORK/jobs-$v.json \
    --label "$v vs torch-seeded" | grep -v '^{'
done
for v in mlx-fp16-16 mlx-q8-32 mlx-q8-16 mlx-q4-32; do
  $PY $HERE/compare.py $WORK/report-mlx-fp16-32.json $WORK/jobs-mlx-fp16-32.json $WORK/jobs-$v.json \
    --label "$v vs mlx-fp16-32" | grep -v '^{'
done
