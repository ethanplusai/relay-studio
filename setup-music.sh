#!/bin/bash
# Install optional local audio analysis, separate from the listener and stem separator.
set -euo pipefail
cd "$(dirname "$0")"
root="$HOME/Library/Application Support/TEMPU Models"
python="$root/runtime/bin/python"
mkdir -p "$root"
if [[ ! -x "$python" ]]; then uv venv --python 3.12 "$root/runtime"; fi
uv pip install --python "$python" 'torch>=2.6,<3' transformers==4.49.0 scipy onnxruntime soundfile 'numpy<2' librosa pretty_midi mir_eval resampy
# Use the bundled ONNX weights without pulling in TensorFlow or Core ML.
uv pip install --python "$python" --no-deps basic-pitch==0.4.0
"$python" - <<'PY'
from pathlib import Path
import tempfile
import urllib.request
from taste import ROOT, HASHES, verify

revision = "12af15fef9d0ac838c3f475bfbbf26d2060dd4f5"
if not ROOT.exists():
    with tempfile.TemporaryDirectory(dir=ROOT.parent) as tmp:
        staged = Path(tmp) / "mert"
        staged.mkdir()
        for name in HASHES:
            urllib.request.urlretrieve(
                f"https://huggingface.co/m-a-p/MERT-v1-95M/resolve/{revision}/{name}",
                staged / name)
        verify(staged)
        staged.rename(ROOT)
verify(ROOT)
from basic_pitch.inference import predict
print("Basic Pitch ONNX and MERT files ready. Restart TEMPU.")
PY
