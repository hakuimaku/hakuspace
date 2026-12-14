#!/usr/bin/env python3
"""Lightweight polyphonic WAV playback daemon for Hikai using libpulse-simple."""

import array
import ctypes
import glob
import os
import signal
import sys
import threading
import time
import wave

SAMPLE_RATE = 48000
CHANNELS = 1
CHUNK_FRAMES = 480  # 10 ms at 48 kHz
CHUNK_BYTES = CHUNK_FRAMES * 2
MAX_ACTIVE_VOICES = 8
IDLE_CLOSE_SEC = 2.0

PA_SAMPLE_S16LE = 3
PA_STREAM_PLAYBACK = 1


class SampleSpec(ctypes.Structure):
    _fields_ = [
        ("format", ctypes.c_int),
        ("rate", ctypes.c_uint32),
        ("channels", ctypes.c_uint8),
    ]


class BufferAttr(ctypes.Structure):
    _fields_ = [
        ("maxlength", ctypes.c_uint32),
        ("tlength", ctypes.c_uint32),
        ("prebuf", ctypes.c_uint32),
        ("minreq", ctypes.c_uint32),
        ("fragsize", ctypes.c_uint32),
    ]


def load_pulse_simple():
    lib = ctypes.CDLL("libpulse-simple.so.0")
    lib.pa_simple_new.restype = ctypes.c_void_p
    lib.pa_simple_new.argtypes = [
        ctypes.c_char_p,
        ctypes.c_char_p,
        ctypes.c_int,
        ctypes.c_char_p,
        ctypes.c_char_p,
        ctypes.POINTER(SampleSpec),
        ctypes.c_void_p,
        ctypes.POINTER(BufferAttr),
        ctypes.POINTER(ctypes.c_int),
    ]
    lib.pa_simple_write.restype = ctypes.c_int
    lib.pa_simple_write.argtypes = [
        ctypes.c_void_p,
        ctypes.c_void_p,
        ctypes.c_size_t,
        ctypes.POINTER(ctypes.c_int),
    ]
    lib.pa_simple_drain.restype = ctypes.c_int
    lib.pa_simple_drain.argtypes = [ctypes.c_void_p, ctypes.POINTER(ctypes.c_int)]
    lib.pa_simple_free.restype = None
    lib.pa_simple_free.argtypes = [ctypes.c_void_p]
    return lib


def load_sounds(sounds_dir):
    sounds = {}
    for path in sorted(glob.glob(os.path.join(sounds_dir, "*.wav"))):
        name = os.path.splitext(os.path.basename(path))[0]
        try:
            with wave.open(path, "rb") as wf:
                if wf.getnchannels() != CHANNELS or wf.getsampwidth() != 2 or wf.getframerate() != SAMPLE_RATE:
                    continue
                raw = wf.readframes(wf.getnframes())
                pcm = array.array("h")
                pcm.frombytes(raw)
                sounds[name] = pcm
        except Exception:
            continue
    return sounds


def main():
    if len(sys.argv) < 2:
        print("usage: hikai_sound_daemon.py <sounds_dir>", file=sys.stderr)
        return 2

    sounds_dir = sys.argv[1]
    try:
        ps = load_pulse_simple()
    except OSError as exc:
        print(f"libpulse-simple unavailable: {exc}", file=sys.stderr)
        return 1

    sounds = load_sounds(sounds_dir)
    if not sounds:
        print(f"no valid WAV sounds found in {sounds_dir}", file=sys.stderr)
        return 1

    spec = SampleSpec(PA_SAMPLE_S16LE, SAMPLE_RATE, CHANNELS)
    # 40 ms target buffer with 10 ms minimum request keeps UI latency low.
    attr = BufferAttr(0xFFFFFFFF, CHUNK_BYTES * 4, 0xFFFFFFFF, CHUNK_BYTES, 0xFFFFFFFF)
    err = ctypes.c_int(0)

    cond = threading.Condition()
    voices = []  # [array('h'), offset, gain_float]
    stopping = False

    def handle_sig(_signum, _frame):
        nonlocal stopping
        with cond:
            stopping = True
            cond.notify_all()

    signal.signal(signal.SIGTERM, handle_sig)
    signal.signal(signal.SIGINT, handle_sig)

    def playback_loop():
        handle = None
        last_active_ts = 0.0
        mix_buf = [0] * CHUNK_FRAMES
        out_arr = array.array("h", [0] * CHUNK_FRAMES)

        def close_stream(drain=False):
            nonlocal handle
            if handle:
                if drain:
                    ps.pa_simple_drain(handle, ctypes.byref(err))
                ps.pa_simple_free(handle)
                handle = None

        try:
            while True:
                with cond:
                    while not voices and not stopping:
                        if handle is not None:
                            remaining = IDLE_CLOSE_SEC - (time.monotonic() - last_active_ts)
                            if remaining <= 0:
                                break
                            cond.wait(timeout=remaining)
                        else:
                            cond.wait()

                    if stopping:
                        break

                    if not voices:
                        if handle is not None and (time.monotonic() - last_active_ts) >= IDLE_CLOSE_SEC:
                            close_stream(drain=True)
                        continue

                    active_snapshot = list(voices)

                if handle is None:
                    handle = ps.pa_simple_new(
                        None,
                        b"hakuspace-sfx",
                        PA_STREAM_PLAYBACK,
                        None,
                        b"ui-sfx",
                        ctypes.byref(spec),
                        None,
                        ctypes.byref(attr),
                        ctypes.byref(err),
                    )
                    if not handle:
                        with cond:
                            voices.clear()
                        continue

                # Mix one 10 ms chunk across all active voices.
                for i in range(CHUNK_FRAMES):
                    mix_buf[i] = 0

                finished = []
                for voice in active_snapshot:
                    pcm, offset, gain = voice
                    avail = min(CHUNK_FRAMES, len(pcm) - offset)
                    if gain == 1.0:
                        for i in range(avail):
                            mix_buf[i] += pcm[offset + i]
                    else:
                        for i in range(avail):
                            mix_buf[i] += int(pcm[offset + i] * gain)
                    voice[1] = offset + avail
                    if voice[1] >= len(pcm):
                        finished.append(voice)

                if finished:
                    with cond:
                        for v in finished:
                            try:
                                voices.remove(v)
                            except ValueError:
                                pass

                for i in range(CHUNK_FRAMES):
                    v = mix_buf[i]
                    if v > 32767:
                        v = 32767
                    elif v < -32767:
                        v = -32767
                    out_arr[i] = v

                raw_chunk = out_arr.tobytes()
                rc = ps.pa_simple_write(handle, raw_chunk, len(raw_chunk), ctypes.byref(err))
                if rc < 0:
                    close_stream(drain=False)
                else:
                    last_active_ts = time.monotonic()
        finally:
            close_stream(drain=False)

    worker = threading.Thread(target=playback_loop, daemon=True)
    worker.start()
    print("ready", flush=True)

    try:
        for raw_line in sys.stdin:
            line = raw_line.strip()
            if not line:
                continue
            if line == "quit":
                break
            parts = line.split()
            if parts[0] == "play" and len(parts) >= 2:
                pcm = sounds.get(parts[1])
                if pcm is None:
                    continue
                try:
                    vol = float(parts[2]) if len(parts) >= 3 else 0.7
                except ValueError:
                    vol = 0.7
                vol = max(0.0, min(1.0, vol))
                if vol <= 0.0:
                    continue
                with cond:
                    if len(voices) >= MAX_ACTIVE_VOICES:
                        voices.pop(0)
                    voices.append([pcm, 0, vol])
                    cond.notify()
    except (OSError, ValueError):
        pass
    finally:
        with cond:
            stopping = True
            cond.notify_all()
        worker.join(timeout=1.0)
    return 0


if __name__ == "__main__":
    sys.exit(main())
