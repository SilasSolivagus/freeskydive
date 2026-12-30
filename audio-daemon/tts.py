"""Interruptible, sentence-at-a-time speech."""
import subprocess
import sys
import tempfile
import threading
import wave
from collections import deque
from pathlib import Path

import numpy as np


class StreamingTTS:
    def __init__(self, backend="macos_say", on_started=None, on_stopped=None,
                 echo=None, voice="Tingting"):
        if backend not in ("mock", "macos_say", "say"):
            raise ValueError("Unknown speech backend")
        self.backend = backend
        self.echo = echo
        self.voices = tuple(dict.fromkeys((voice, "Meijia", None)))
        self.on_started = on_started or (lambda response_id, sentence: None)
        self.on_stopped = on_stopped or (lambda response_id, reason: None)
        self._cv = threading.Condition()
        self._queue = deque()
        self._active = self._process = None
        self._closed = False
        self._worker = threading.Thread(target=self._run, daemon=True)
        self._worker.start()

    def enqueue(self, response_id, sentence):
        if not isinstance(sentence, str) or not sentence.strip():
            raise ValueError("Expected a nonempty sentence")
        with self._cv:
            if self._closed:
                raise RuntimeError("Speech queue closed")
            self._queue.append((response_id, sentence))
            self._cv.notify()

    def stop(self, reason="interrupted", response_id=None):
        with self._cv:
            self._queue = deque(job for job in self._queue
                                if response_id is not None and job[0] != response_id)
            if not self._active:
                return
            job, cancel = self._active
            if response_id is not None and job[0] != response_id:
                return
            cancel.set()
            if self._process:
                self._process.kill()
            self._finish(reason)

    def _finish(self, reason):
        job, _ = self._active
        self._active = self._process = None
        if self.echo is not None:
            self.echo.clear_playback()
        self.on_stopped(job[0], reason)

    def close(self):
        with self._cv:
            self._closed = True
            self.stop()
            self._cv.notify_all()
        if threading.current_thread() != self._worker:
            self._worker.join()

    def _run(self):
        while True:
            with self._cv:
                self._cv.wait_for(lambda: self._closed or self._queue)
                if self._closed:
                    return
                job = self._queue.popleft()
                cancel = threading.Event()
                self._active = job, cancel
                self.on_started(*job)
            reason = "done"
            try:
                if self.backend == "mock":
                    cancel.wait(max(0.4, len(job[1]) * 0.08))
                else:
                    self._say(job[1], cancel)
            except (OSError, ValueError, wave.Error, EOFError) as exc:
                print(f"TTS: {exc}", file=sys.stderr)
                reason = "interrupted"
            with self._cv:
                if not cancel.is_set():
                    self._finish(reason)

    def _execute(self, args, cancel, pcm=None):
        with self._cv:
            if cancel.is_set():
                return False
            self._process = proc = subprocess.Popen(
                args, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL)
            if pcm is not None:
                self.echo.played(pcm, 16000)
        return proc.wait() == 0

    def _say(self, sentence, cancel):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "speech.wav"
            for voice in self.voices:
                if cancel.is_set():
                    return
                args = ["/usr/bin/say"]
                if voice:
                    args.extend(["-v", voice])
                if self.echo is not None:
                    args.extend(["-o", path, "--data-format=LEI16@16000"])
                if not self._execute([*args, "--", sentence], cancel):
                    continue
                if self.echo is None:
                    return
                # Play the exact synthesized signal used as AEC reference.
                try:
                    with wave.open(str(path), "rb") as wav:
                        pcm = np.frombuffer(wav.readframes(wav.getnframes()), "<i2")
                except (FileNotFoundError, EOFError, wave.Error):
                    continue
                if pcm.size and self._execute(
                        ["/usr/bin/afplay", path], cancel, pcm.astype(np.float32) / 32768):
                    return
            if self.echo is not None and not cancel.is_set():
                print("No playable WAV. Trying direct say without echo reference.",
                      file=sys.stderr)
                if self._execute(["/usr/bin/say", "--", sentence], cancel):
                    return
            if not cancel.is_set():
                raise OSError("No usable speech voice or output device")
