# Benchmarks

## Test setup

- Lenovo ThinkBook 14 G8+ IPH
- Intel Core Ultra X7 358H, Intel Arc B390 iGPU, Intel AI Boost NPU
- 30 GB shared LPDDR5X memory
- Arch Linux, OpenVINO 2026.5.0
- Model: `paloik/Qwen3-ASR-1.7B-int8-ov`
- Fcitx5 5.1.25, fcitx5-vinput 2.4.2 daemon

The test audio was synthesized with `edge-tts` using the
`zh-CN-XiaoxiaoNeural` voice, then converted to 16 kHz mono S16_LE:

```bash
edge-tts --voice zh-CN-XiaoxiaoNeural \
  --text "今天天气不错，我们下午三点开会，记得带上笔记本电脑。" \
  --write-media short.mp3

ffmpeg -y -i short.mp3 -ar 16000 -ac 1 -c:a pcm_s16le short.wav
```

Two clips were used: 5.54 s and 19.85 s.

## Full decode (`--selftest`)

The server was run with `--selftest` on the same WAV and the reported decode
time / RTF were recorded:

```bash
qwen3-asr-ov-server --device GPU --selftest short.wav
qwen3-asr-ov-server --device NPU --selftest short.wav
```

| Audio | GPU decode | GPU RTF | NPU decode | NPU RTF |
|---|---|---|---|---|
| 5.54 s | 0.67 s | 0.120 | 0.86 s | 0.155 |
| 19.85 s | 1.36 s | 0.069 | 2.06 s | 0.104 |

Both backends produced identical Chinese text with punctuation.

## Streaming

`tests/feed_wav.py` sends the WAV through the real provider script in 50 ms
chunks at real-time pace and timestamps every `partial` / `final` line. This is
the same path used by the vinput daemon, minus the Fcitx5 UI.

| | GPU | NPU |
|---|---|---|
| First partial (5.54 s clip) | 0.79 s | 1.06 s |
| First partial (19.85 s clip) | 0.68 s | 1.06 s |
| Partial interval (19.85 s clip) | ~1.2–1.5 s | ~1.8–2.5 s |
| Final after release (19.85 s clip) | ~2.1 s | ~2.5 s |

The growing partial interval is expected: every partial is a full re-decode of
the audio received so far. Short push-to-talk sentences keep the cost small;
long continuous speech increases it.

## Notes

- TTS audio is clean; real microphones add noise, accent, and clipping, so
  accuracy in daily use may be lower.
- The NPU compiler prints `Missed bounds for input with dynamic dims` during
  model compilation. It is a warning about dynamic shapes, not a failure.
- The GPU is roughly 1.5–2x faster for this model. The NPU is still well above
  real time and leaves the iGPU free.
