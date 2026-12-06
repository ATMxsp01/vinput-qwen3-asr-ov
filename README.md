# vinput-qwen3-asr-ov

A local, streaming Chinese/English speech-to-text provider for
[fcitx5-vinput](https://github.com/fcitx5-vinput/fcitx5-vinput), running
[Qwen3-ASR-1.7B](https://huggingface.co/Qwen/Qwen3-ASR-1.7B) through OpenVINO
on an Intel iGPU or NPU.

The provider speaks vinput's JSONL streaming protocol, keeps the model resident
in a small systemd user service, and returns cumulative `partial` text while
you speak plus one `final` result when you release the key.

## Features

- Fully local inference; no network access after the model is downloaded.
- Intel iGPU (`GPU`) and Intel NPU (`NPU`) backends through OpenVINO.
- Streaming partial results (about 1 second behind speech on a short utterance).
- Long-lived model process; the per-recording helper only opens a Unix socket.
- One-command GPU/NPU switch.
- No model weights or caches are stored in this repository.

## Requirements

- Arch Linux (other distributions should work with equivalent packages).
- Fcitx5 and fcitx5-vinput 2.4.2 or newer.
- `uv` for the installer (`sudo pacman -S --needed uv`). It is only used to
  download the project-local Python; it is not needed at runtime.
- OpenVINO 2026.4 or newer (installed into a venv by `install.sh`).
- The OpenVINO IR model
  [`paloik/Qwen3-ASR-1.7B-int8-ov`](https://huggingface.co/paloik/Qwen3-ASR-1.7B-int8-ov)
  (about 2.3 GB).

For the iGPU backend:

```bash
sudo pacman -S --needed intel-compute-runtime level-zero-loader
```

For the NPU backend:

```bash
sudo pacman -S --needed intel-npu-driver intel-npu-compiler
sudo usermod -aG render "$USER"
```

Log out and back in after adding the group. Check that the device is visible:

```bash
ls -l /dev/accel/accel0
# after running install.sh:
~/.local/share/qwen3-asr-ov/venv/bin/python -c \
  "import openvino as ov; print(ov.Core().available_devices)"
```

`available_devices` should contain `NPU`.

## Install

```bash
git clone https://github.com/ATMxsp01/vinput-qwen3-asr-ov.git
cd vinput-qwen3-asr-ov
./install.sh --device npu --download-model --activate
```

Useful variants:

```bash
./install.sh --device gpu --download-model --activate   # iGPU
./install.sh --device npu                               # model already present
HF_ENDPOINT=https://hf-mirror.com ./install.sh --device npu --download-model
```

`install.sh` prefers `/usr/bin/python3` rather than whatever `python3` happens
to be first in `PATH`. This avoids creating the venv with a conda or other
interpreter whose OpenVINO wheel may not enumerate the GPU. Override it with
`PYTHON=/path/to/python3 ./install.sh ...` if needed.

What the installer does:

1. Installs the helper scripts into `~/.local/bin`.
2. Installs a project-local CPython 3.14 with `uv` into
   `~/.local/share/qwen3-asr-ov/python`, creates
   `~/.local/share/qwen3-asr-ov/venv` from it, and installs OpenVINO.
3. Downloads the model (with `--download-model`).
4. Installs and enables `qwen3-asr-ov.service` as a systemd user unit.
5. Adds the `qwen3-asr-ov.streaming` command provider to
   `~/.config/vinput/config.json` and, with `--activate`, makes it active.

The model is stored at:

```
~/.local/share/qwen3-asr/Qwen3-ASR-1.7B-int8-ov
```

## Project-local Python runtime

The venv is based on a standalone CPython installed under
`~/.local/share/qwen3-asr-ov/python`, not on `/usr/bin/python3` or conda. The
`pyvenv.cfg` inside the venv points at that interpreter, and the installed
`qwen3-asr-ov-server` / `vinput-qwen3asr-provider` scripts are rewritten to use
the venv interpreter directly. Neither the service nor the vinput helper needs
the system Python at runtime.

You can therefore remove other Python environments (including conda or an old
venv) without affecting this service. Do not remove
`~/.local/share/qwen3-asr-ov/python` while the service is in use.

`uv` is only needed when installing or rebuilding. On Arch, install it with:

```bash
sudo pacman -S --needed uv
```

If you prefer to use an existing interpreter instead, pass
`PYTHON=/path/to/python3` to `install.sh`; in that case the venv follows that
interpreter's upgrade lifecycle.

## vinput configuration

The installer writes a provider entry equivalent to:

```json
{
  "id": "qwen3-asr-ov.streaming",
  "type": "command",
  "command": "/home/you/.local/bin/vinput-qwen3asr-provider",
  "env": {
    "QASR_SOCKET": "/run/user/1000/qwen3-asr-ov.sock"
  },
  "timeout_ms": 60000
}
```

The `.streaming` suffix is required: vinput selects its command-streaming
backend from that suffix. If you edit the config manually, stop `vinput-daemon`
first, edit the JSON, then start it again; otherwise the daemon may overwrite
your changes on exit.

## Switch between NPU and GPU

```bash
qwen3-asr-device npu
qwen3-asr-device gpu
```

This updates `~/.config/qwen3-asr-ov.env` and restarts the service.

You can also edit the file directly:

```ini
QASR_DEVICE=NPU
# QASR_LANGUAGE=Chinese
```

`QASR_LANGUAGE` is optional; leave it empty for automatic language detection.
Use `Chinese` to force Chinese output.

## Service management

```bash
systemctl --user status qwen3-asr-ov
systemctl --user restart qwen3-asr-ov
journalctl --user -u qwen3-asr-ov -f
```

The model stays resident while the service runs. A cold start takes a few
seconds; after OpenVINO has populated its cache, restarts take about one second.

## Architecture

```
Fcitx5 + vinput-daemon
        │  JSONL: audio_base64 / finish / cancel
        ▼
vinput-qwen3asr-provider          (short-lived, stdlib only)
        │  same JSONL over a Unix socket
        ▼
qwen3-asr-ov-server               (long-lived, model resident)
        │
        ├── OpenVINO GPU  (Intel Arc iGPU)
        └── OpenVINO NPU  (Intel AI Boost)
```

The server accumulates 16 kHz mono S16_LE audio. Every ~0.9 seconds it
re-decodes the current buffer and emits a cumulative `partial`. On `finish` it
runs one final decode and emits `final` followed by `closed`.

## Benchmarks

Measured on a Lenovo ThinkBook 14 G8+ IPH (Intel Core Ultra X7 358H, Arc B390
iGPU, 30 GB RAM), OpenVINO 2026.5, int8 model.

| Audio | GPU decode | GPU RTF | NPU decode | NPU RTF |
|---|---|---|---|---|
| 5.54 s | 0.67 s | 0.120 | 0.86 s | 0.155 |
| 19.85 s | 1.36 s | 0.069 | 2.06 s | 0.104 |

Streaming behavior on 19.85 s of audio:

| | GPU | NPU |
|---|---|---|
| First partial | 0.68 s | 1.06 s |
| Partial interval | ~1.2–1.5 s | ~1.8–2.5 s |
| Final after release | ~2.1 s | ~2.5 s |

Both backends produced identical text with punctuation in the test set. The GPU
is faster for this model; the NPU leaves the iGPU free and is usually more
power-efficient.

See [docs/BENCHMARKS.md](docs/BENCHMARKS.md) for the methodology. The test audio
was synthesized with `edge-tts`; it is clean speech, so real-world accuracy may
be lower.

## Limitations

- This is not a native streaming model. Each partial is a full re-decode of the
  audio received so far, so the cost and latency grow with utterance length.
  Short push-to-talk sentences work well; very long continuous speech will feel
  less responsive.
- The model is a community int8 OpenVINO conversion. Accuracy was verified on
  Chinese TTS clips and manual dictation, not on a public benchmark suite.
- NPU support depends on the Intel driver/compiler stack and on the `render`
  group; it is more fragile than the iGPU path.
- Early auto-commit of streaming text is a separate fcitx5-vinput addon patch:
  <https://github.com/fcitx5-vinput/fcitx5-vinput/pull/814>. Without it, long
  preedits are folded by vinput's `MaxStreamingDisplayWidth`.
- LLM post-processing scenes can rewrite the full transcript. The auto-commit
  patch therefore disables itself for those scenes.

## Troubleshooting

Check the service first:

```bash
systemctl --user status qwen3-asr-ov
journalctl --user -u qwen3-asr-ov -n 50 --no-pager
```

- **NPU is not listed by OpenVINO**: check `intel-npu-driver`,
  `intel-npu-compiler`, `render` group membership, and `/dev/accel/accel0`
  permissions. A re-login is required after `usermod`.
- **Provider is not active**: `vinput provider list`. Activate it with
  `vinput provider use qwen3-asr-ov.streaming`, or rerun `install.sh --activate`.
- **No text appears**: verify the socket path in the vinput provider entry
  matches `QASR_SOCKET` in the systemd unit (`%t/qwen3-asr-ov.sock`).
- **Model missing**: run `./scripts/download-model.sh`.
- **GPU does not initialize**: install `intel-compute-runtime` and
  `level-zero-loader`, then check `ov.Core().available_devices`.

## License

This project is MIT licensed. Qwen3-ASR is Apache-2.0; OpenVINO is Apache-2.0.
The model is downloaded separately and is not redistributed here.
