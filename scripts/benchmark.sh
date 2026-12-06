#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DATA_HOME="${XDG_DATA_HOME:-$HOME/.local/share}"
VENV_DIR="${VENV_DIR:-$DATA_HOME/qwen3-asr-ov/venv}"

if [[ $# -lt 1 ]]; then
  echo "usage: $0 <16k-mono-s16le.wav> [GPU|NPU]" >&2
  echo
  echo "Generate a test clip with, for example:" >&2
  echo "  pip install edge-tts" >&2
  echo "  edge-tts --voice zh-CN-XiaoxiaoNeural --text '今天天气不错，我们下午三点开会。' \\" >&2
  echo "    --write-media /tmp/test.mp3" >&2
  echo "  ffmpeg -i /tmp/test.mp3 -ar 16000 -ac 1 -c:a pcm_s16le /tmp/test.wav" >&2
  exit 2
fi

WAV="$1"
DEVICE="${2:-NPU}"

if [[ ! -x "$VENV_DIR/bin/python" ]]; then
  echo "error: run ./install.sh first (missing $VENV_DIR/bin/python)" >&2
  exit 1
fi

exec "$VENV_DIR/bin/python" "$ROOT/bin/qwen3-asr-ov-server" \
  --device "$DEVICE" --selftest "$WAV"
