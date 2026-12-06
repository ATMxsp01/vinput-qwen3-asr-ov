#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DATA_HOME="${XDG_DATA_HOME:-$HOME/.local/share}"
VENV_DIR="${VENV_DIR:-$DATA_HOME/qwen3-asr-ov/venv}"
MODEL_DIR="${MODEL_DIR:-$DATA_HOME/qwen3-asr/Qwen3-ASR-1.7B-int8-ov}"
MODEL_REPO="${MODEL_REPO:-paloik/Qwen3-ASR-1.7B-int8-ov}"

if [[ ! -x "$VENV_DIR/bin/hf" ]]; then
  echo "error: run ./install.sh first (missing $VENV_DIR/bin/hf)" >&2
  exit 1
fi

echo "Downloading $MODEL_REPO to $MODEL_DIR"
if [[ -n "${HF_ENDPOINT:-}" ]]; then
  echo "Using HF_ENDPOINT=$HF_ENDPOINT"
fi
"$VENV_DIR/bin/hf" download "$MODEL_REPO" --local-dir "$MODEL_DIR"
echo "Done."
