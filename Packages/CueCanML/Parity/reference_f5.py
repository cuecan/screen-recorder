"""The PyTorch reference for cuecan-ml's parity check, run in the bake-off's `f5` environment.

    python reference_f5.py <jobs.json> <report.json> [--make-noise] [--mel-out DIR]

Runs F5-TTS's own `CFM.sample` exactly as the bake-off's `runner_f5.py` does (OpenF5-TTS-Base, EMA weights,
FP32, 32 steps unless the jobs file says otherwise), with one change: the starting noise comes from each job's
`noise` file (`.npy`, `[1, frames, 100]` float32) instead of `torch.randn`, so cuecan-ml can be fed the same
noise and the two outputs compared sample by sample. `--make-noise` writes those files first, from NumPy with
the job's seed. `--mel-out` also saves each window's log-mel, for checking the front end.
"""

import argparse
import json
import os
import sys
import time

os.environ.setdefault("PYTORCH_ENABLE_MPS_FALLBACK", "1")
os.environ.setdefault("HF_HUB_OFFLINE", "1")

import numpy as np  # noqa: E402
import soundfile as sf  # noqa: E402
import torch  # noqa: E402
from cached_path import cached_path  # noqa: E402
from hydra.utils import get_class  # noqa: E402
from omegaconf import OmegaConf  # noqa: E402

import f5_tts.model.cfm as cfm_module  # noqa: E402
from f5_tts.infer.utils_infer import load_checkpoint, load_vocoder  # noqa: E402
from f5_tts.model import CFM  # noqa: E402
from f5_tts.model.utils import get_tokenizer  # noqa: E402

CONFIG = "hf://mrfakename/OpenF5-TTS-Base/config.yaml"
CHECKPOINT = "hf://mrfakename/OpenF5-TTS-Base/model.pt"
VOCAB = "hf://mrfakename/OpenF5-TTS-Base/vocab.txt"
TARGET_RMS = 0.1


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("jobs")
    parser.add_argument("report")
    parser.add_argument("--make-noise", action="store_true")
    parser.add_argument("--mel-out")
    args = parser.parse_args()
    jobs_file = json.load(open(args.jobs))
    steps = jobs_file.get("steps", 32)
    cfg = jobs_file.get("cfgStrength", 2.0)
    sway = jobs_file.get("swayCoef", -1.0)
    device = "mps" if torch.backends.mps.is_available() else "cpu"

    config = OmegaConf.load(str(cached_path(CONFIG)))
    mel = config.model.mel_spec
    vocab, vocab_size = get_tokenizer(str(cached_path(VOCAB)), "custom")
    backbone = get_class(f"f5_tts.model.{config.model.backbone}")
    model = CFM(
        transformer=backbone(**config.model.arch, text_num_embeds=vocab_size, mel_dim=mel.n_mel_channels),
        mel_spec_kwargs=dict(n_fft=mel.n_fft, hop_length=mel.hop_length, win_length=mel.win_length,
                             n_mel_channels=mel.n_mel_channels, target_sample_rate=mel.target_sample_rate,
                             mel_spec_type=mel.mel_spec_type),
        odeint_kwargs=dict(method="euler"),
        vocab_char_map=vocab,
    ).to(device)
    model = load_checkpoint(model, str(cached_path(CHECKPOINT)), device, use_ema=True)
    vocoder = load_vocoder(vocoder_name=mel.mel_spec_type, is_local=False, device=device)
    rate, hop = mel.target_sample_rate, mel.hop_length

    real_randn = torch.randn
    report = {"device": device, "torch": torch.__version__, "steps": steps, "cfgStrength": cfg, "jobs": []}
    for job in jobs_file["jobs"]:
        started = time.perf_counter()
        audio, sr = sf.read(job["wav"], dtype="float32")
        assert sr == rate
        text_length = len(job["text"])
        frames = 1 + len(audio) // hop
        length = max(text_length, frames) + 1
        if args.make_noise:
            noise = np.random.default_rng(job.get("seed", 0)).standard_normal((1, length, 100)).astype(np.float32)
            np.save(job["noise"], noise)
        noise = torch.from_numpy(np.load(job["noise"]))
        assert noise.shape == (1, length, 100), (noise.shape, length)

        def fixed_noise(*shape, **kwargs):
            assert tuple(shape) == (length, 100), shape
            return noise[0].to(device=kwargs.get("device"), dtype=kwargs.get("dtype"))

        wave = torch.from_numpy(audio).unsqueeze(0)
        rms = torch.sqrt(torch.mean(wave**2))
        if rms < TARGET_RMS:
            wave = wave * TARGET_RMS / rms
        wave = wave.to(device)
        cfm_module.torch.randn = fixed_noise
        try:
            with torch.inference_mode():
                original = model.mel_spec(wave).permute(0, 2, 1)
                if args.mel_out:
                    np.save(os.path.join(args.mel_out, job["id"].replace("/", "_") + "-mel.npy"),
                            original.cpu().numpy())
                start = round(job["spanStart"] * rate / hop)
                end = round(job["spanEnd"] * rate / hop)
                cond = torch.cat([original[:, :start], torch.zeros(1, end - start, original.shape[2], device=device),
                                  original[:, end:]], dim=1)
                mask = torch.ones(1, cond.shape[1], dtype=torch.bool, device=device)
                mask[:, start:end] = False
                generated, _ = model.sample(cond=cond, text=[job["text"]], duration=cond.shape[1], steps=steps,
                                            cfg_strength=cfg, sway_sampling_coef=sway, seed=None, edit_mask=mask)
                out = vocoder.decode(generated.to(torch.float32).permute(0, 2, 1)).squeeze(0).cpu()
        finally:
            cfm_module.torch.randn = real_randn
        if rms < TARGET_RMS:
            out = out * rms / TARGET_RMS
        sf.write(job["out"], out.numpy(), rate, subtype="FLOAT")
        report["jobs"].append({"id": job["id"], "ok": True, "seconds": time.perf_counter() - started,
                               "maskStart": start * hop / rate, "maskEnd": end * hop / rate})
        print(job["id"], f"{report['jobs'][-1]['seconds']:.2f}s", flush=True)
    json.dump(report, open(args.report, "w"), indent=2)


if __name__ == "__main__":
    sys.exit(main())
