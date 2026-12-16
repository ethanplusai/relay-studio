"""Offline music evidence for TEMPU. Input files are staged by the native host."""
import hashlib
import json
import os
from pathlib import Path
import sys

os.environ.update(HF_HUB_OFFLINE="1", TRANSFORMERS_OFFLINE="1", HF_HUB_DISABLE_TELEMETRY="1")
ROOT = Path.home() / "Library/Application Support/TEMPU Models/mert"
HASHES = {
    "config.json": "ea2627c4c7825cd66f3c944b6b966331604c35928174e0100cd4a82829424e32",
    "configuration_MERT.py": "ae0ec2bab8f59c724ba9878a7c20b67210189536ea62d34a56775968e9decb03",
    "modeling_MERT.py": "6c3ee73cef6f0c30ef494f88d96f891fa6925ffe663fa391b512f4b57abecc6c",
    "preprocessor_config.json": "cc5a5e4a5d3b1a758a5ed984b2eaa15bb0522d811d44a9eed82bfca4baa0dc8f",
    "pytorch_model.bin": "a2b8b747f72c06e0595aeae41ae5473f4364938c6b39b2c58be38c48e6bd3fcd",
}


def verify(root):
    for name, digest in HASHES.items():
        with (root / name).open("rb") as file:
            if hashlib.file_digest(file, "sha256").hexdigest() != digest:
                raise ValueError("Unexpected MERT file: " + name)


def analyze(mix, part):
    import numpy as np
    import soundfile as sf
    import torch
    from transformers import AutoModel
    from basic_pitch.inference import predict
    verify(ROOT)
    torch.set_num_threads(4)
    model = AutoModel.from_pretrained(str(ROOT), trust_remote_code=True,
                                      local_files_only=True, weights_only=True).eval()
    samples, rate = sf.read(mix, dtype="float32")
    if rate != 24000 or samples.shape != (3 * 5 * rate, 2):
        raise ValueError("Expected three five-second sections")
    sections = samples.mean(axis=1).reshape(3, -1)
    valid = np.std(sections, axis=1) > 1e-5
    if not valid.any():
        raise ValueError("No music in the selected sections")
    x = torch.from_numpy(sections[valid])
    x = (x - x.mean(1, keepdim=True)) / x.std(1, keepdim=True).clamp_min(1e-5)
    with torch.inference_mode():
        h = model(x, output_hidden_states=True).hidden_states
        embeds = torch.nn.functional.normalize(h[6].mean(1), dim=1)
        center = torch.nn.functional.normalize(embeds.mean(0), dim=0)
    notes = []
    if part:
        _, _, events = predict(part, minimum_note_length=90, frame_threshold=0.35,
                               multiple_pitch_bends=False)
        notes = [[round(float(t), 3), int(p), round(float(end - t), 3)]
                 for t, end, p, amp, _ in sorted(events, key=lambda e: e[0])[:48]]
    return dict(vector=center.numpy().round(6).tolist(), notes=notes,
                sectionCosines=(embeds @ embeds.T).numpy().round(4).tolist(),
                activeSections=np.where(valid)[0].tolist())


if __name__ == "__main__":
    print("TEMPU_AUDIO " + json.dumps(analyze(sys.argv[1], sys.argv[2] if len(sys.argv)>2 else None), allow_nan=False))
