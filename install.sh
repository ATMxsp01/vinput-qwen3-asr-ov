#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BIN_DIR="${BIN_DIR:-$HOME/.local/bin}"
UNIT_DIR="${UNIT_DIR:-$HOME/.config/systemd/user}"
DATA_HOME="${XDG_DATA_HOME:-$HOME/.local/share}"
VENV_DIR="${VENV_DIR:-$DATA_HOME/qwen3-asr-ov/venv}"
MODEL_DIR="${MODEL_DIR:-$DATA_HOME/qwen3-asr/Qwen3-ASR-1.7B-int8-ov}"
MODEL_REPO="${MODEL_REPO:-paloik/Qwen3-ASR-1.7B-int8-ov}"
VINPUT_CONFIG="${VINPUT_CONFIG:-$HOME/.config/vinput/config.json}"
SOCKET_DIR="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
SOCKET="$SOCKET_DIR/qwen3-asr-ov.sock"
ENV_FILE="$HOME/.config/qwen3-asr-ov.env"

DEVICE="GPU"
ACTIVATE=0
DOWNLOAD=0
VINPUT_STOPPED=0

restart_vinput_on_exit() {
  if [[ "$VINPUT_STOPPED" == 1 ]]; then
    systemctl --user start vinput-daemon.service >/dev/null 2>&1 || true
  fi
}
trap restart_vinput_on_exit EXIT

usage() {
  cat <<'EOF'
Usage: ./install.sh [options]

Options:
  --device gpu|npu     Backend to configure (default: gpu)
  --download-model     Download the OpenVINO model with Hugging Face Hub
  --activate           Make the provider active in vinput
  -h, --help           Show this help

Environment overrides:
  BIN_DIR, UNIT_DIR, VENV_DIR, MODEL_DIR, VINPUT_CONFIG, HF_ENDPOINT, PYTHON
EOF
}

die() {
  echo "error: $*" >&2
  exit 1
}

if [[ -z "${PYTHON:-}" ]]; then
  if [[ -x /usr/bin/python3 ]]; then
    PYTHON=/usr/bin/python3
  else
    PYTHON="$(command -v python3 || true)"
  fi
fi
[[ -n "$PYTHON" && -x "$PYTHON" ]] || die "python3 is required"

while (($# > 0)); do
  case "$1" in
    --device)
      [[ $# -ge 2 ]] || die "--device requires a value"
      DEVICE="$(printf '%s' "$2" | tr '[:lower:]' '[:upper:]')"
      shift 2
      ;;
    --download-model)
      DOWNLOAD=1
      shift
      ;;
    --activate)
      ACTIVATE=1
      shift
      ;;
    -h | --help)
      usage
      exit 0
      ;;
    *)
      die "unknown option: $1"
      ;;
  esac
done

case "$DEVICE" in
  GPU | NPU) ;;
  *) die "--device must be gpu or npu" ;;
esac

"$PYTHON" -c 'import sys; raise SystemExit(0 if sys.version_info >= (3, 10) else 1)' ||
  die "Python 3.10 or newer is required"
echo "Using $("$PYTHON" --version 2>&1) at $PYTHON"

install -d "$BIN_DIR" "$UNIT_DIR" "$HOME/.config"
install -m 0755 "$ROOT/bin/qwen3-asr-ov-server" "$BIN_DIR/"
install -m 0755 "$ROOT/bin/vinput-qwen3asr-provider" "$BIN_DIR/"
install -m 0755 "$ROOT/bin/qwen3-asr-device" "$BIN_DIR/"
install -m 0644 "$ROOT/systemd/qwen3-asr-ov.service" "$UNIT_DIR/"

if [[ ! -f "$ENV_FILE" ]]; then
  printf '# Qwen3-ASR device: NPU or GPU\nQASR_DEVICE=%s\n' "$DEVICE" >"$ENV_FILE"
elif grep -q '^QASR_DEVICE=' "$ENV_FILE"; then
  sed -i "s/^QASR_DEVICE=.*/QASR_DEVICE=$DEVICE/" "$ENV_FILE"
else
  printf 'QASR_DEVICE=%s\n' "$DEVICE" >>"$ENV_FILE"
fi

if [[ -x "$VENV_DIR/bin/python" ]]; then
  VENV_VERSION="$("$VENV_DIR/bin/python" -c 'import sys; print(f"{sys.version_info.major}.{sys.version_info.minor}")')"
  WANT_VERSION="$("$PYTHON" -c 'import sys; print(f"{sys.version_info.major}.{sys.version_info.minor}")')"
  if [[ "$VENV_VERSION" != "$WANT_VERSION" ]]; then
    echo "Recreating venv: Python $VENV_VERSION -> $WANT_VERSION"
    rm -rf "$VENV_DIR"
  fi
fi

if [[ ! -x "$VENV_DIR/bin/python" ]]; then
  echo "Creating Python virtual environment at $VENV_DIR"
  "$PYTHON" -m venv "$VENV_DIR"
fi

echo "Installing OpenVINO dependencies"
"$VENV_DIR/bin/pip" install -q -U pip
"$VENV_DIR/bin/pip" install -q -U \
  openvino openvino-genai openvino-tokenizers huggingface-hub soundfile numpy

MODEL_READY=0
if [[ -f "$MODEL_DIR/openvino_language_model.bin" ]]; then
  MODEL_READY=1
elif [[ "$DOWNLOAD" == 1 ]]; then
  echo "Downloading $MODEL_REPO to $MODEL_DIR"
  "$VENV_DIR/bin/hf" download "$MODEL_REPO" --local-dir "$MODEL_DIR"
  MODEL_READY=1
else
  echo
  echo "Model not found at $MODEL_DIR"
  echo "Download it with:"
  echo "  $VENV_DIR/bin/hf download $MODEL_REPO --local-dir $MODEL_DIR"
  echo "or rerun this script with --download-model."
  echo
fi

if [[ -f "$VINPUT_CONFIG" ]]; then
  if systemctl --user is-active --quiet vinput-daemon.service; then
    VINPUT_STOPPED=1
    systemctl --user stop vinput-daemon.service
  fi

  cp "$VINPUT_CONFIG" "$VINPUT_CONFIG.bak.$(date +%Y%m%d-%H%M%S)"

  VINPUT_CONFIG="$VINPUT_CONFIG" \
    PROVIDER_CMD="$BIN_DIR/vinput-qwen3asr-provider" \
    QASR_SOCKET="$SOCKET" \
    ACTIVATE="$ACTIVATE" \
    "$PYTHON" - <<'PY'
import json
import os
import tempfile

path = os.environ["VINPUT_CONFIG"]
activate = os.environ["ACTIVATE"] == "1"
entry = {
    "id": "qwen3-asr-ov.streaming",
    "type": "command",
    "command": os.environ["PROVIDER_CMD"],
    "env": {"QASR_SOCKET": os.environ["QASR_SOCKET"]},
    "timeout_ms": 60000,
}

with open(path, encoding="utf-8") as handle:
    config = json.load(handle)

asr = config.setdefault("asr", {})
providers = [
    provider
    for provider in asr.get("providers", [])
    if provider.get("id") != entry["id"]
]
providers.append(entry)
asr["providers"] = providers
if activate:
    asr["active_provider"] = entry["id"]

directory = os.path.dirname(path)
fd, temporary = tempfile.mkstemp(dir=directory, prefix=".vinput-config-", text=True)
with os.fdopen(fd, "w", encoding="utf-8") as handle:
    json.dump(config, handle, ensure_ascii=False, indent=2)
    handle.write("\n")
os.replace(temporary, path)
PY

  if [[ "$VINPUT_STOPPED" == 1 ]]; then
    systemctl --user start vinput-daemon.service
    VINPUT_STOPPED=0
  fi
else
  echo "vinput config not found at $VINPUT_CONFIG; skipping provider registration."
fi

systemctl --user daemon-reload
systemctl --user enable qwen3-asr-ov.service

if [[ "$MODEL_READY" == 1 ]]; then
  systemctl --user restart qwen3-asr-ov.service
  sleep 1
  systemctl --user --no-pager status qwen3-asr-ov.service | head -8 || true
else
  echo "Service enabled but not started until the model is available."
fi

echo
echo "Installed."
echo "  device:   $DEVICE"
echo "  socket:   $SOCKET"
echo "  provider: $BIN_DIR/vinput-qwen3asr-provider"
echo "  logs:     journalctl --user -u qwen3-asr-ov -f"
echo
echo "If auto-commit is enabled in the vinput addon, keep it off for LLM scenes."
