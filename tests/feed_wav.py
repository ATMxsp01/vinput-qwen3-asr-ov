#!/usr/bin/env python3
import base64
import json
import os
import subprocess
import sys
import threading
import time
import wave

PROVIDER = os.path.expanduser("~/.local/bin/vinput-qwen3asr-provider")
SOCKET = os.environ.get(
    "QASR_SOCKET",
    os.path.join(os.environ.get("XDG_RUNTIME_DIR", f"/run/user/{os.getuid()}"),
                 "qwen3-asr-ov.sock"),
)

wav_path = sys.argv[1]
realtime = "--fast" not in sys.argv

with wave.open(wav_path, "rb") as wav:
    assert wav.getnchannels() == 1 and wav.getsampwidth() == 2
    assert wav.getframerate() == 16000
    frames = wav.readframes(wav.getnframes())

env = dict(os.environ)
env["QASR_SOCKET"] = SOCKET
proc = subprocess.Popen(
    [PROVIDER],
    stdin=subprocess.PIPE,
    stdout=subprocess.PIPE,
    stderr=subprocess.PIPE,
    env=env,
)
start = time.monotonic()


def reader(stream, prefix):
    for raw in stream:
        line = raw.decode().rstrip()
        print(f"[{time.monotonic() - start:6.2f}s] {prefix}{line}", flush=True)


threads = [
    threading.Thread(target=reader, args=(proc.stdout, ""), daemon=True),
    threading.Thread(target=reader, args=(proc.stderr, "stderr: "), daemon=True),
]
for thread in threads:
    thread.start()

chunk_bytes = 800 * 2
for offset in range(0, len(frames), chunk_bytes):
    chunk = frames[offset : offset + chunk_bytes]
    message = {
        "type": "audio",
        "audio_base64": base64.b64encode(chunk).decode(),
    }
    proc.stdin.write((json.dumps(message) + "\n").encode())
    proc.stdin.flush()
    if realtime:
        time.sleep(len(chunk) / 2 / 16000)

proc.stdin.write(b'{"type":"finish"}\n')
proc.stdin.flush()
proc.stdin.close()
return_code = proc.wait(timeout=90)
for thread in threads:
    thread.join(timeout=2)
print(f"provider exit {return_code}, audio {len(frames) / 32000:.2f}s")
