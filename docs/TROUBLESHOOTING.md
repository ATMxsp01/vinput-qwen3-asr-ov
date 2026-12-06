# Troubleshooting

## Check the basics

```bash
systemctl --user status qwen3-asr-ov
journalctl --user -u qwen3-asr-ov -n 50 --no-pager
vinput provider list
vinput daemon status
```

The provider must be listed as `qwen3-asr-ov.streaming` and be active.

## OpenVINO does not see the NPU

```bash
~/.local/share/qwen3-asr-ov/venv/bin/python -c \
  "import openvino as ov; print(ov.Core().available_devices)"
```

Expected: `['CPU', 'GPU', 'NPU']`.

Check:

```bash
pacman -Q intel-npu-driver intel-npu-compiler
ls -l /dev/accel/accel0
id -Gn | tr ' ' '\n' | grep render
```

`/dev/accel/accel0` is normally `root:render 0660`. Add your user to the
`render` group and log out/in:

```bash
sudo usermod -aG render "$USER"
```

Until you log out, a temporary ACL can bridge the current session:

```bash
sudo setfacl -m "u:$USER:rw" /dev/accel/accel0
```

## OpenVINO does not see the GPU

```bash
pacman -Q intel-compute-runtime level-zero-loader
ls -l /dev/dri/renderD128
```

Install the two packages with `pacman -S intel-compute-runtime level-zero-loader`
and restart the service.

If `python3` in your shell is a conda or other non-system interpreter, the venv
may have been created with it. The installer now prefers `/usr/bin/python3`;
recreate the venv and retry:

```bash
rm -rf ~/.local/share/qwen3-asr-ov/venv
PYTHON=/usr/bin/python3 ./install.sh --device gpu --activate
```

## Service starts but the provider gets no text

1. Check that the service is listening:

   ```bash
   ls -l /run/user/$(id -u)/qwen3-asr-ov.sock
   ```

2. Check that the vinput provider entry uses the same socket:

   ```bash
   jq '.asr.providers[] | select(.id=="qwen3-asr-ov.streaming")' \
     ~/.config/vinput/config.json
   ```

3. Test the server directly with a WAV:

   ```bash
   ./scripts/benchmark.sh /path/to/16k.wav NPU
   ```

4. If the provider exits, its stderr is surfaced by the vinput notification
   system. Check the daemon log:

   ```bash
   journalctl --user -u vinput-daemon -n 50 --no-pager
   ```

## Model missing or incomplete

```bash
ls ~/.local/share/qwen3-asr/Qwen3-ASR-1.7B-int8-ov/openvino_language_model.bin
./scripts/download-model.sh
```

Hugging Face is sometimes slow from mainland China. Use a mirror:

```bash
HF_ENDPOINT=https://hf-mirror.com ./scripts/download-model.sh
```

## Python / OpenVINO import errors

The service runs the virtual environment interpreter directly:

```
~/.local/share/qwen3-asr-ov/venv/bin/python
```

That venv is based on the project-local interpreter under
`~/.local/share/qwen3-asr-ov/python`, not on the system Python. If it is broken
or you want to rebuild it after changing `PYTHON_VERSION`:

```bash
rm -rf ~/.local/share/qwen3-asr-ov/venv
./install.sh --device npu
```

Use `PYTHON_DIR=/path/to/python-root` to keep the standalone Python elsewhere,
or `PYTHON=/path/to/python3` to use an existing interpreter instead.

## `Missed bounds for input with dynamic dims`

This is an NPU compiler message about dynamic shapes. The model still compiles
and runs; it is not a fatal error. It is expected with variable-length audio.

## Auto-commit does not trigger

Auto-commit is a separate fcitx5-vinput addon patch:
<https://github.com/fcitx5-vinput/fcitx5-vinput/pull/814>.

It requires:

- `AutoCommitWidth` greater than 0 in `~/.config/fcitx5/conf/vinput.conf`;
- the same prefix to appear in two consecutive partial results;
- raw dictation mode (not command mode, and not an LLM scene).

If it still does not trigger, check the Fcitx5 log for
`auto-committed stable prefix` and `final commit strips early-committed prefix`.
