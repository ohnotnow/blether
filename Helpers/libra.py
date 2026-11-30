# /// script
# requires-python = ">=3.12"
# dependencies = [
#   "libra-tts @ git+https://github.com/ekambrar100/Libra-TTS@2642632179db91866041ba1a90d0988705217a09",
#   "soundfile>=0.13",
#   "numpy",
# ]
# ///
"""blether's Libra helper: Libra-TTS on MLX, kept alive by the app, spoken to in JSON lines.

Run with `uv run Helpers/libra.py`. Libra is a 0.3B distillation of Qwen3-TTS by an independent
author, Apache-2.0. Its MLX code is only in the author's own package, which is not on PyPI, so the
dependency above pins a commit; the weights are pinned to a Hugging Face revision below, so code and
weights cannot drift apart. On the M6 it made speech 5 to 9 times faster than real time
(2026-11-30, ant blether-8PMvD).

Same protocol as kokoro.py. Eight preset voices, each able to speak all of Libra's languages; the
language of each sentence is detected from its script, Latin script read as English. Sending
Libra a language code with English text does not give an accent (tried 2026-11-30), so requests
carry none.
  helper -> app   {"event": "status", "message": "..."}            any number, before ready
  helper -> app   {"event": "ready", "voices": [{"id", "name", "language"}, ...]}   once
  helper -> app   {"event": "fatal", "message": "..."}             then exit 1
  app -> helper   {"id": "...", "text": "...", "voice": "maya", "out": "/abs/path.wav"}
                  An unknown voice (a profile just switched from another provider) speaks as
                  Libra's default voice.
  helper -> app   {"id": "...", "ok": true}  or  {"id": "...", "ok": false, "error": "..."}
Output is 24 kHz mono 16-bit PCM WAV, brought to the same loudness as Pocket's (see normalised).
stderr is free-form logging.
"""

import json
import sys
import time

# The protocol owns stdout; libraries get stderr (see kokoro.py).
PROTOCOL_OUT = sys.stdout
sys.stdout = sys.stderr

MODEL_REPO = "Ekam/Libra-TTS"
# The weights as of 2026-11-28, which the pinned package commit was tested with.
MODEL_REVISION = "a29b9e64155bffd08966f180502ca412cb358c92"
# What libra_tts.config.model_dir fetches for the MLX backend.
MODEL_FILES = ["config.json", "tokenizer.json", "frontend/*", "model.safetensors", "codec.safetensors"]
# Libra's voices came out about 5 dB louder than Kokoro's (2026-11-30), so every clip is brought to
# Pocket's speech level with the same ceiling. Copied from pocket.py's normalised; keep them alike.
TARGET_RMS_DB = -20.0
PEAK_CEILING_DB = -1.0
SPEECH_FLOOR_DB = -50.0


def send(obj: dict) -> None:
    PROTOCOL_OUT.write(json.dumps(obj) + "\n")
    PROTOCOL_OUT.flush()


def status(message: str) -> None:
    send({"event": "status", "message": message})


def log(message: str) -> None:
    print(message, file=sys.stderr, flush=True)


def normalised(audio):
    """Scaled so the speech averages TARGET_RMS_DB, or less if that would push a peak past the ceiling."""
    import numpy as np

    speech = audio[np.abs(audio) > 10 ** (SPEECH_FLOOR_DB / 20)]
    peak = float(np.max(np.abs(audio))) if audio.size else 0.0
    if speech.size == 0 or peak == 0.0:
        return audio
    rms = float(np.sqrt(np.mean(speech**2)))
    gain = min(10 ** (TARGET_RMS_DB / 20) / rms, 10 ** (PEAK_CEILING_DB / 20) / peak)
    return audio * gain


def main() -> int:
    try:
        status("loading libraries")
        import mlx.core as mx
        import soundfile as sf
        from huggingface_hub import snapshot_download
        from libra_tts import LibraTTS

        status("loading model (first run downloads about 1 GB)")
        t0 = time.perf_counter()
        path = snapshot_download(MODEL_REPO, revision=MODEL_REVISION, allow_patterns=MODEL_FILES)
        tts = LibraTTS(path, backend="mlx")
        voices = [{"id": v["name"], "name": v["display"], "language": "en"} for v in tts.cfg.voices.values()]
        default_voice = tts.cfg.default_voice
        log(f"model loaded in {time.perf_counter() - t0:.1f}s, {len(voices)} voices")

        status("warming up")
        t0 = time.perf_counter()
        tts.synthesize("Ready.", voice=default_voice)
        mx.clear_cache()
        log(f"warm-up took {time.perf_counter() - t0:.1f}s")
    except BaseException as exc:  # noqa: BLE001
        send({"event": "fatal", "message": f"{type(exc).__name__}: {exc}"})
        return 1

    send({"event": "ready", "voices": voices})
    known = {v["id"] for v in voices}

    for line in sys.stdin:
        line = line.strip()
        if not line:
            continue
        try:
            request = json.loads(line)
            request_id = request["id"]
            text, voice, out = request["text"], request["voice"], request["out"]
        except (ValueError, KeyError, TypeError) as exc:
            log(f"bad request ignored: {exc!r}: {line[:200]}")
            continue
        if voice not in known:
            log(f"no voice {voice!r}, speaking as {default_voice}")
            voice = default_voice
        t0 = time.perf_counter()
        try:
            audio = normalised(tts.synthesize(text, voice=voice))
            sf.write(out, audio, tts.sample_rate, subtype="PCM_16")
        except BaseException as exc:  # noqa: BLE001
            send({"id": request_id, "ok": False, "error": f"{type(exc).__name__}: {exc}"[:300]})
            continue
        finally:
            # MLX keeps freed GPU buffers for reuse, up to the whole memory limit by default; the
            # Breeze helper held 17 GB after five replies without this (2026-09-23).
            mx.clear_cache()
        log(f"{voice}: {len(audio) / tts.sample_rate:.1f}s of audio in {time.perf_counter() - t0:.2f}s")
        send({"id": request_id, "ok": True})
    return 0


if __name__ == "__main__":
    sys.exit(main())
