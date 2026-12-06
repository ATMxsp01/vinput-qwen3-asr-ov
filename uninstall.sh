#!/usr/bin/env bash
set -euo pipefail

BIN_DIR="${BIN_DIR:-$HOME/.local/bin}"
UNIT_DIR="${UNIT_DIR:-$HOME/.config/systemd/user}"
DATA_HOME="${XDG_DATA_HOME:-$HOME/.local/share}"
VENV_DIR="${VENV_DIR:-$DATA_HOME/qwen3-asr-ov/venv}"
MODEL_DIR="${MODEL_DIR:-$DATA_HOME/qwen3-asr/Qwen3-ASR-1.7B-int8-ov}"
VINPUT_CONFIG="${VINPUT_CONFIG:-$HOME/.config/vinput/config.json}"
ENV_FILE="$HOME/.config/qwen3-asr-ov.env"
PURGE=0

usage() {
  cat <<'EOF'
Usage: ./uninstall.sh [--purge]

  --purge   Also remove the virtual environment, model, and OpenVINO caches.
EOF
}

while (($# > 0)); do
  case "$1" in
    --purge)
      PURGE=1
      shift
      ;;
    -h | --help)
      usage
      exit 0
      ;;
    *)
      echo "error: unknown option: $1" >&2
      exit 1
      ;;
  esac
done

systemctl --user disable --now qwen3-asr-ov.service 2>/dev/null || true
rm -f "$UNIT_DIR/qwen3-asr-ov.service" "$ENV_FILE"
rm -f "$BIN_DIR/qwen3-asr-ov-server" "$BIN_DIR/vinput-qwen3asr-provider" \
  "$BIN_DIR/qwen3-asr-device"
systemctl --user daemon-reload

if [[ -f "$VINPUT_CONFIG" ]]; then
  VINPUT_WAS_ACTIVE=0
  if systemctl --user is-active --quiet vinput-daemon.service; then
    VINPUT_WAS_ACTIVE=1
    systemctl --user stop vinput-daemon.service
  fi

  cp "$VINPUT_CONFIG" "$VINPUT_CONFIG.bak.$(date +%Y%m%d-%H%M%S)"

  VINPUT_CONFIG="$VINPUT_CONFIG" python3 - <<'PY'
import json
import os
import tempfile

path = os.environ["VINPUT_CONFIG"]
with open(path, encoding="utf-8") as handle:
    config = json.load(handle)

asr = config.get("asr", {})
providers = [
    provider
    for provider in asr.get("providers", [])
    if provider.get("id") != "qwen3-asr-ov.streaming"
]
asr["providers"] = providers
if asr.get("active_provider") == "qwen3-asr-ov.streaming":
    ids = [provider.get("id") for provider in providers]
    asr["active_provider"] = "sherpa-onnx" if "sherpa-onnx" in ids else (ids[0] if ids else "")
config["asr"] = asr

directory = os.path.dirname(path)
fd, temporary = tempfile.mkstemp(dir=directory, prefix=".vinput-config-", text=True)
with os.fdopen(fd, "w", encoding="utf-8") as handle:
    json.dump(config, handle, ensure_ascii=False, indent=2)
    handle.write("\n")
os.replace(temporary, path)
PY

  if [[ "$VINPUT_WAS_ACTIVE" == 1 ]]; then
    systemctl --user start vinput-daemon.service
  fi
fi

if [[ "$PURGE" == 1 ]]; then
  rm -rf "$VENV_DIR" "$MODEL_DIR" "$HOME/.cache/qwen3-asr-ov" "$HOME/.cache/qwen3-asr-ov-npu"
  rmdir "$DATA_HOME/qwen3-asr-ov" 2>/dev/null || true
  rmdir "$DATA_HOME/qwen3-asr" 2>/dev/null || true
fi

echo "Uninstalled. Existing vinput config backups were kept."
