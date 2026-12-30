"""FreeSkydive audio IPC. Only emit protocol records on stdout."""
import argparse
import json
import os
import queue
import sys
import threading
import time
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import numpy as np

from echo import EchoFilter, detect_macos_voice_processing
from tts import StreamingTTS

RATE = 16000
WINDOW = 512
_output = threading.Lock()


def emit(**record):
    with _output:
        print(json.dumps(dict(record, ts=time.time()), ensure_ascii=False), flush=True)


def load_models():
    import sherpa_onnx as sherpa

    root = Path(os.getenv("FREESKYDIVE_STT_DIR",
                          "~/.dsh/speech-to-text/sensevoice/models")).expanduser()
    tokens = next((p for p in sorted(root.rglob("tokens.txt"))
                   if any(p.parent.glob("model*.onnx"))), None)
    silero = next(root.rglob("silero*.onnx"), None)
    if not tokens or not silero:
        raise FileNotFoundError(f"Missing SenseVoice or Silero files under {root}")
    model = min(tokens.parent.glob("model*.onnx"), key=lambda p: ("int8" not in p.name, p.name))
    config = sherpa.VadModelConfig()
    config.silero_vad.model = str(silero)
    config.silero_vad.min_speech_duration = 0.064
    config.silero_vad.min_silence_duration = 0.35
    config.sample_rate = RATE
    if not config.validate():
        raise ValueError("Invalid Silero configuration")
    vad = sherpa.VoiceActivityDetector(config, buffer_size_in_seconds=30)
    recognizer = sherpa.OfflineRecognizer.from_sense_voice(
        model=str(model), tokens=str(tokens), language="zh", use_itn=True, num_threads=2)
    return vad, recognizer


class VoiceInput:
    """Optional AVAudioEngine voice-processing capture via PyObjC."""
    def __init__(self, receive):
        from AVFoundation import AVAudioEngine
        self.engine = AVAudioEngine.alloc().init()
        node = self.engine.inputNode()
        ok, error = node.setVoiceProcessingEnabled_error_(True, None)
        if not ok:
            raise RuntimeError(str(error))
        fmt = node.outputFormatForBus_(0)
        rate = fmt.sampleRate()
        if not rate:
            raise RuntimeError("No input device")

        def tap(buffer, when):
            n = buffer.frameLength()
            samples = np.asarray(buffer.floatChannelData()[0][:n], np.float32)
            receive(np.interp(np.arange(0, n, rate / RATE), np.arange(n),
                              samples).astype(np.float32))

        node.installTapOnBus_bufferSize_format_block_(0, 1024, fmt, tap)
        ok, error = self.engine.startAndReturnError_(None)
        if not ok:
            self.close()
            raise RuntimeError(str(error))

    def close(self):
        self.engine.stop()
        self.engine.inputNode().removeTapOnBus_(0)


class Daemon:
    def __init__(self, mock):
        self.mock = mock
        self.tts = self.mic = self.echo = self.worker = None
        self.muted = False
        self.epoch = 0
        self.counter = 0
        self.frames = queue.Queue(maxsize=64)
        self.exit = threading.Event()
        self.inference = ThreadPoolExecutor(max_workers=1)
        self.guard = threading.RLock()
        self.last_level = 0
        self.item = None
        self.suppress_until = 0.0

    def start(self, cmd):
        if self.tts:
            raise ValueError("Already started")
        mode = cmd.get("aec", "auto")
        if mode not in ("auto", "software", "macos", "off"):
            raise ValueError("Invalid aec mode")
        self.muted = bool(cmd.get("micMuted", False))
        if not self.mock:
            self.vad, self.recognizer = load_models()
            if mode in ("auto", "macos") and detect_macos_voice_processing():
                try:
                    self.mic = VoiceInput(self.receive)
                    mode = "macos"
                except Exception as exc:
                    print(f"Voice processing unavailable: {exc}", file=sys.stderr)
            if self.mic is None:
                import sounddevice as sd
                mic = sd.InputStream(
                    samplerate=RATE, channels=1, dtype="float32", blocksize=WINDOW,
                    callback=lambda data, *_: self.receive(data[:, 0].copy()))
                try:
                    mic.start()
                except Exception:
                    mic.close()
                    raise
                self.mic = mic
        if mode != "off" and not isinstance(self.mic, VoiceInput):
            mode = "software"
        if mode == "software":
            self.echo = EchoFilter()
        backend = "mock" if self.mock else "macos_say"
        self.tts = StreamingTTS(
            backend, echo=self.echo,
            on_started=lambda rid, text: emit(event="tts.started", responseId=rid, sentence=text),
            on_stopped=lambda rid, reason: emit(event="tts.stopped", responseId=rid, reason=reason))
        emit(event="ready", aecMode=mode, sttEngine="mock" if self.mock else "sensevoice",
             ttsEngine=backend)
        self.worker = threading.Thread(target=self.listen, daemon=True)
        self.worker.start()

    def receive(self, data):
        epoch = self.epoch
        if self.muted:
            if self.echo is not None:
                self.echo.reference(len(data))
            return
        try:
            self.frames.put_nowait((epoch, data))
        except queue.Full:
            if self.mock:
                raise ValueError("Simulation queue full")

    def level(self, rms):
        now = time.monotonic()
        if now - self.last_level >= 0.055:
            emit(event="audio.level", rms=float(rms))
            self.last_level = now

    def begin(self):
        self.counter += 1
        self.item = f"u{self.counter}"
        self.started = time.monotonic()
        self.warmed = False
        emit(event="vad.speech_started", itemId=self.item)

    def warmup(self):
        if not self.warmed and time.monotonic() - self.started >= 0.14:
            self.warmed = True
            emit(event="vad.warmup_140ms", itemId=self.item)

    def finish(self, duration):
        emit(event="vad.speech_stopped", itemId=self.item, durationMs=duration)
        self.item = None

    def simulate(self, epoch, text, duration):
        with self.guard:
            if epoch != self.epoch:
                return
            if self.item is None and time.monotonic() < self.suppress_until:
                return
            self.begin()
        while not self.exit.is_set():
            with self.guard:
                if epoch != self.epoch:
                    return
                elapsed = time.monotonic() - self.started
                self.level(0.12)
                self.warmup()
                if elapsed >= duration / 1000:
                    item = self.item
                    self.finish(duration)
                    emit(event="transcript.final", itemId=item, text=text, inferMs=0.0)
                    return
                delay = min(0.06, duration / 1000 - elapsed)
                if not self.warmed:
                    delay = min(delay, 0.14 - elapsed)
            self.exit.wait(delay)

    def decode(self, epoch, item, samples):
        try:
            start = time.monotonic()
            stream = self.recognizer.create_stream()
            stream.accept_waveform(RATE, samples)
            self.recognizer.decode_stream(stream)
            with self.guard:
                if epoch == self.epoch and not self.exit.is_set():
                    emit(event="transcript.final", itemId=item, text=stream.result.text.strip(),
                         inferMs=round((time.monotonic() - start) * 1000, 1))
        except Exception as exc:
            print(f"Recognition failed: {exc}", file=sys.stderr)

    def process(self, frame, epoch):
        if self.echo is not None:
            frame = self.echo.clean(frame, self.echo.reference(len(frame)))
        if self.item is None and time.monotonic() < self.suppress_until:
            frame = np.zeros_like(frame)
        self.level(np.sqrt(np.mean(frame ** 2)))
        self.vad.accept_waveform(frame)
        if self.item is None and self.vad.is_speech_detected():
            self.begin()
        if self.item:
            self.warmup()
        while not self.vad.empty():
            if self.item is None:
                self.begin()
            samples = np.array(self.vad.front.samples, dtype=np.float32)
            self.vad.pop()
            item = self.item
            self.finish(round(len(samples) * 1000 / RATE))
            self.inference.submit(self.decode, epoch, item, samples)

    def listen(self):
        pending = np.empty(0, np.float32)
        previous = None
        while not self.exit.is_set():
            try:
                epoch, data = self.frames.get(timeout=0.06)
            except queue.Empty:
                if self.mock and not self.muted:
                    self.level(0)
                continue
            if self.mock:
                self.simulate(epoch, *data)
                continue
            with self.guard:
                if epoch != self.epoch:
                    continue
                if previous != epoch:
                    self.vad.reset()
                    pending = np.empty(0, np.float32)
                    previous = epoch
                pending = np.concatenate((pending, data))
                while len(pending) >= WINDOW:
                    self.process(pending[:WINDOW], epoch)
                    pending = pending[WINDOW:]

    def command(self, cmd):
        name = cmd["cmd"]
        if name == "ping":
            return
        if name == "start":
            self.start(cmd)
        elif not self.tts:
            raise ValueError("Call start first")
        elif name == "speak":
            self.tts.enqueue(cmd["responseId"], cmd["sentence"])
        elif name == "stop_speaking":
            self.tts.stop("interrupted", cmd.get("responseId"))
        elif name == "set_mic_muted":
            with self.guard:
                if self.muted != cmd["muted"]:
                    self.epoch += 1
                    self.muted = cmd["muted"]
                    if self.item:
                        self.finish(round((time.monotonic() - self.started) * 1000))
        elif name == "suppress_typing":
            duration_ms = max(0.0, float(cmd.get("durationMs", 1250)))
            with self.guard:
                self.suppress_until = max(self.suppress_until, time.monotonic() + duration_ms / 1000.0)
        elif name == "simulate_utterance" and self.mock:
            self.receive((cmd["text"], max(1, int(cmd.get("durationMs", 320)))))
        else:
            raise ValueError(f"Unknown command: {name}")

    def close(self):
        self.exit.set()
        if self.tts:
            self.tts.close()
        if self.mic:
            self.mic.close()
        if self.worker:
            self.worker.join()
        self.inference.shutdown(cancel_futures=True)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--mock", action="store_true")
    daemon = Daemon(parser.parse_args().mock)
    try:
        for line in sys.stdin:
            ident = None
            try:
                cmd = json.loads(line)
                ident = cmd["id"]
                if cmd["cmd"] == "shutdown":
                    break
                daemon.command(cmd)
                emit(id=ident, ok=True)
            except Exception as exc:
                emit(id=ident, ok=False, error=str(exc))
        else:
            return
    finally:
        daemon.close()
    emit(id=ident, ok=True)


if __name__ == "__main__":
    main()
