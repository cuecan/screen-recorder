#!/usr/bin/env python3
"""Makes Smooth cut's default model folder from OpenF5-TTS-Base and Vocos.

    prepare-openf5-safetensors.py [--out DIR] [--dtype fp16|fp32] [--quantize none|8|4]
                                  [--cuecan-ml PATH] [--hf-home DIR] [--online]

OpenF5-TTS-Base publishes a whole training checkpoint, `model.pt` (raw weights, EMA weights and Adam's state,
5.2 GB). Inference uses only the EMA weights, so this writes just those as `model.safetensors`, under F5-TTS's
own names and PyTorch's layout; `cuecan-ml` reads that layout directly. It also writes Vocos as
`vocos.safetensors` with its `vocos_config.yaml`, copies `vocab.txt`, and writes `manifest.json` with the
sources, each file's SHA-256, and the weights version `cuecan-ml` would compute.

`--quantize 8` or `4` quantizes the transformer blocks with `cuecan-ml quantize`, which needs a built
`cuecan-ml` (`scripts/build-cuecan-ml.sh`).

It reads the Hugging Face cache and stays offline unless `--online` is given, at the pinned revisions below.
Needs Python with torch, safetensors and huggingface_hub: the bake-off's `f5` environment has them.

Only Apache-2.0 / MIT weights go in: never point this at a CC BY-NC checkpoint.
"""

import argparse
import hashlib
import json
import os
import shutil
import subprocess
import sys
import tempfile

OPENF5 = ("mrfakename/OpenF5-TTS-Base", "28e45df3acf0595c9febf233d7d82b409708ce2c")
VOCOS = ("charactr/vocos-mel-24khz", "0feb3fdd929bcd6649e0e7c5a688cf7dd012ef21")
DEFAULT_OUT = os.path.expanduser("~/Library/Application Support/CueCan/Models/smooth-cut-f5")
DEFAULT_HF_HOME = os.path.expanduser("~/bakeoff-eval/cut-smoothing/hf-cache")
LICENCES = [
    "model.safetensors and vocab.txt: OpenF5-TTS-Base (mrfakename/OpenF5-TTS-Base), Apache-2.0; "
    "trained on Emilia-YODAS, CC BY 4.0. The F5-TTS architecture and code: MIT.",
    "vocos.safetensors and vocos_config.yaml: Vocos (charactr/vocos-mel-24khz), MIT.",
]


def sha256_file(path):
    digest = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(8 << 20), b""):
            digest.update(chunk)
    return digest.hexdigest()


def weights_version(model_path, vocab_path, quantization):
    """The same fingerprint `cuecan-ml` computes when a folder has no manifest: SHA-256 over the model file,
    then the vocabulary file, then the quantization mode."""
    digest = hashlib.sha256()
    with open(model_path, "rb") as f:
        for chunk in iter(lambda: f.read(8 << 20), b""):
            digest.update(chunk)
    with open(vocab_path, "rb") as f:
        digest.update(f.read())
    digest.update(quantization.encode())
    return digest.hexdigest()


def fetch(repo, revision, name):
    from huggingface_hub import hf_hub_download

    path = hf_hub_download(repo, name, revision=revision)
    # Large files are stored under their SHA-256, so the blob's name is the source checksum.
    blob = os.path.basename(os.path.realpath(path))
    return path, blob if len(blob) == 64 else sha256_file(path)


def write_unquantized(folder, dtype):
    import torch
    from safetensors.torch import save_file

    model_pt, model_sha = fetch(*OPENF5, "model.pt")
    vocab, vocab_sha = fetch(*OPENF5, "vocab.txt")
    config, _ = fetch(*OPENF5, "config.yaml")
    vocos_bin, vocos_sha = fetch(*VOCOS, "pytorch_model.bin")
    vocos_config, vocos_config_sha = fetch(*VOCOS, "config.yaml")

    checkpoint = torch.load(model_pt, map_location="cpu", mmap=True, weights_only=True)
    ema = checkpoint["ema_model_state_dict"]
    target = {"fp16": torch.float16, "fp32": torch.float32}[dtype]
    tensors = {}
    for name, value in ema.items():
        if not name.startswith("ema_model.transformer."):
            continue  # the `initted` and `step` counters, and anything outside the transformer
        name = name[len("ema_model.transformer."):]
        if name == "rotary_embed.inv_freq":
            continue  # computed by cuecan-ml
        tensors[name] = value.to(target).contiguous()
    save_file(tensors, os.path.join(folder, "model.safetensors"),
              metadata={"format": "cuecan-f5-v1-base", "layout": "pytorch", "source": "ema_model_state_dict"})
    del checkpoint, ema, tensors

    vocos = torch.load(vocos_bin, map_location="cpu", weights_only=True)
    vocos = {k: v.to(torch.float32).contiguous() for k, v in vocos.items()
             if not k.startswith("feature_extractor.") and not k.endswith(".window")}
    save_file(vocos, os.path.join(folder, "vocos.safetensors"), metadata={"format": "vocos", "layout": "pytorch"})
    shutil.copyfile(vocos_config, os.path.join(folder, "vocos_config.yaml"))
    shutil.copyfile(vocab, os.path.join(folder, "vocab.txt"))

    import yaml

    # cuecan-ml runs only F5-TTS v1 Base; stop here if the pinned config ever says otherwise.
    with open(config) as f:
        arch = yaml.safe_load(f)["model"]["arch"]
    expected = {"dim": 1024, "depth": 22, "heads": 16, "ff_mult": 2, "text_dim": 512, "conv_layers": 4}
    for key, value in expected.items():
        if arch.get(key) != value:
            raise SystemExit(f"OpenF5's config has {key}={arch.get(key)}, not F5-TTS v1 Base's {value}.")

    return {
        "openf5": {"repo": OPENF5[0], "revision": OPENF5[1], "file": "model.pt", "sha256": model_sha,
                   "weights": "ema_model_state_dict", "vocab": "vocab.txt", "vocabSha256": vocab_sha},
        "vocos": {"repo": VOCOS[0], "revision": VOCOS[1], "file": "pytorch_model.bin", "sha256": vocos_sha,
                  "config": "config.yaml", "configSha256": vocos_config_sha},
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--out", default=DEFAULT_OUT)
    parser.add_argument("--dtype", choices=["fp16", "fp32"], default="fp16")
    parser.add_argument("--quantize", choices=["none", "8", "4"], default="none")
    parser.add_argument("--group-size", type=int, default=64)
    parser.add_argument("--cuecan-ml", default=None, help="the cuecan-ml executable, for --quantize")
    parser.add_argument("--hf-home", default=os.environ.get("HF_HOME", DEFAULT_HF_HOME))
    parser.add_argument("--online", action="store_true", help="allow downloading from Hugging Face")
    args = parser.parse_args()

    os.environ["HF_HOME"] = args.hf_home
    os.environ["HF_HUB_OFFLINE"] = "0" if args.online else "1"
    out = os.path.abspath(args.out)
    os.makedirs(out, exist_ok=True)

    if args.quantize == "none":
        sources = write_unquantized(out, args.dtype)
        quantization = None
    else:
        if not args.cuecan_ml:
            raise SystemExit("--quantize needs --cuecan-ml, the built helper.")
        with tempfile.TemporaryDirectory() as work:
            sources = write_unquantized(work, args.dtype)
            subprocess.run([args.cuecan_ml, "quantize", "--model", work, "--out", out,
                            "--bits", args.quantize, "--group-size", str(args.group_size)], check=True)
        quantization = {"bits": int(args.quantize), "groupSize": args.group_size}

    mode = f"affine-{quantization['bits']}-{quantization['groupSize']}" if quantization else "none"
    names = ["model.safetensors", "vocab.txt", "vocos.safetensors", "vocos_config.yaml"]
    for n in names:
        os.chmod(os.path.join(out, n), 0o644)  # safetensors writes 0600; the app bundle needs them readable
    files = {n: {"bytes": os.path.getsize(os.path.join(out, n)), "sha256": sha256_file(os.path.join(out, n))}
             for n in names}
    manifest = {
        "format": "cuecan-smooth-cut-model",
        "architecture": "F5-TTS v1 Base",
        "weightsVersion": weights_version(os.path.join(out, "model.safetensors"), os.path.join(out, "vocab.txt"), mode),
        "dtype": {"fp16": "float16", "fp32": "float32"}[args.dtype],
        "quantization": quantization,
        "steps": 32,
        "cfgStrength": 2.0,
        "swayCoef": -1.0,
        "seamSeconds": 0.3,
        "sources": sources,
        "files": files,
        "licences": LICENCES,
    }
    with open(os.path.join(out, "manifest.json"), "w") as f:
        json.dump(manifest, f, indent=2)
        f.write("\n")
    print(f"{out}: {files['model.safetensors']['bytes'] / 2**20:.1f} MiB model, version {manifest['weightsVersion']}")


if __name__ == "__main__":
    sys.exit(main())
