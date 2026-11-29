# Parity check

Scripts that compare `cuecan-ml` with F5-TTS's own PyTorch on the bake-off's cuts. They need the bake-off's
environments and work folder under `~/bakeoff-eval/cut-smoothing/` (`private/scripts/cut-smoothing-bakeoff`
makes them), and run outside the tests.

| Script | Environment | What it does |
| --- | --- | --- |
| `make_jobs.py` | any Python 3 | Jobs files from Round 3's OpenF5 300 ms jobs, one per variant. |
| `reference_f5.py` | `f5` | PyTorch FP32 with the starting noise read from a file, so both sides use the same noise. |
| `run_variants.sh` | zsh | Runs `cuecan-ml` on each variant in its own process, with `/usr/bin/time -l`. |
| `compare.py`, `compare_all.sh` | `f5` | Correlation, SNR and log-spectral distance on the regenerated span. |
| `splice_pack.py` | `dsp` | Splices each output into the cut with the bake-off's own `infill.splice_span`, for listening. |
| `make_fixtures.py` | `f5` | The unit tests' mel and tokenizer fixtures. |

The order the Round 4 findings ran them in:

```sh
P=~/bakeoff-eval/cut-smoothing/env/f5/bin/python
S=~/bakeoff-eval/cut-smoothing/work/jobs-post-voice-openf5-tts-round3.json
W=<the Round 4 listening folder>/work
M=~/Library/Application\ Support/CueCan/Models
$P make_jobs.py $S $W torch-fp32-samenoise --same-noise --cuts c01 c04 c07 c11   # and the mlx-* variants
HF_HOME=~/bakeoff-eval/cut-smoothing/hf-cache $P reference_f5.py $W/jobs-torch-fp32-samenoise.json \
  $W/report-torch-fp32-samenoise.json --make-noise
./run_variants.sh build/cuecan-ml/cuecan-ml $W "$M" mlx-fp32-samenoise=smooth-cut-f5-fp32 …
./compare_all.sh $P $W $S ~/bakeoff-eval/cut-smoothing/work/report-post-voice-openf5-tts-round3.json
```
