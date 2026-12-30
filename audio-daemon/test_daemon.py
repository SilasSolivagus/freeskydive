import json
import queue
import subprocess
import sys
import threading
import time
import unittest
import warnings
import wave
from contextlib import redirect_stderr
from io import StringIO
from pathlib import Path
from unittest.mock import Mock, patch

import numpy as np

from daemon import Daemon
from echo import EchoFilter
from tts import StreamingTTS


class AudioTests(unittest.TestCase):
    def test_echo(self):
        rng = np.random.default_rng(42)
        n = 16000 * 5
        far = rng.normal(0, 0.15, n).astype(np.float32)
        echo = np.zeros_like(far)
        for delay, gain in [(371, 0.7), (579, -0.25), (1208, 0.14)]:
            echo[delay:] += far[:-delay] * gain
        near = rng.normal(0, 0.08, 16000)
        heard = echo.copy()
        heard[-16000:] += near
        with warnings.catch_warnings(record=True) as caught:
            warnings.simplefilter("always")
            aec = EchoFilter()
            aec.played(np.repeat(far, 3), 48000)
            blocks = []
            for i in range(0, n, 320):
                frame = heard[i:i+320]
                blocks.append(aec.clean(frame, aec.reference(len(frame))))
            cleaned = np.concatenate(blocks)
            np.testing.assert_array_equal(aec.reference(32), np.zeros(32))
            tail = slice(-32000, -16000)
            erle = 10 * np.log10(np.mean(echo[tail]**2) / np.mean(cleaned[tail]**2))
            corr = np.corrcoef(near, cleaned[-16000:])[0, 1]
        self.assertEqual(caught, [])
        print(f"ERLE {erle:.2f} dB, barge-in correlation {corr:.6f}, 0 warnings")
        self.assertGreater(erle, 20)
        self.assertGreater(corr, 0.85)

    def test_tts(self):
        events = queue.Queue()
        tts = StreamingTTS("mock", lambda *args: events.put(args),
                           lambda *args: events.put(args))
        self.addCleanup(tts.close)
        tts.enqueue("r1", "第一句很长，需要立即打断。")
        tts.enqueue("r1", "这句应被清空。")
        self.assertEqual(events.get(timeout=1), ("r1", "第一句很长，需要立即打断。"))
        start = time.monotonic()
        tts.stop("interrupted")
        self.assertEqual(events.get(timeout=0.2), ("r1", "interrupted"))
        self.assertLess(time.monotonic() - start, 0.2)
        tts.enqueue("r2", "你好。")
        self.assertEqual(events.get(timeout=1), ("r2", "你好。"))
        self.assertEqual(events.get(timeout=1), ("r2", "done"))
        self.assertTrue(events.empty())

    def test_empty_say_output(self):
        calls = []

        def run(args, **kwargs):
            calls.append(args)
            if "-o" in args:
                with wave.open(str(args[args.index("-o") + 1]), "wb") as wav:
                    wav.setparams((1, 2, 16000, 0, "NONE", ""))
            return Mock(wait=Mock(return_value=0))

        events = queue.Queue()
        with patch("tts.subprocess.Popen") as popen, redirect_stderr(StringIO()) as log:
            popen.side_effect = run
            tts = StreamingTTS(echo=EchoFilter(), on_stopped=lambda *a: events.put(a))
            try:
                tts.enqueue("r", "你好")
                self.assertEqual(events.get(timeout=2), ("r", "done"))
            finally:
                tts.close()
            self.assertIn("without echo reference", log.getvalue())
            self.assertEqual(calls[-1], ["/usr/bin/say", "--", "你好"])

    def test_protocol(self):
        proc = subprocess.Popen(
            [sys.executable, str(Path(__file__).with_name("daemon.py")), "--mock"],
            stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
            text=True, encoding="utf-8")
        lines = queue.Queue()
        def read():
            for line in proc.stdout:
                lines.put(line)
            lines.put(None)

        reader = threading.Thread(target=read, daemon=True)
        reader.start()
        pending = []
        ident = 0

        def expect(**fields):
            deadline = time.monotonic() + 5
            while True:
                for i, record in enumerate(pending):
                    if fields.items() <= record.items():
                        return pending.pop(i)
                line = lines.get(timeout=max(0, deadline - time.monotonic()))
                self.assertIsNotNone(line, f"EOF waiting for {fields}")
                record = json.loads(line)
                self.assertIsInstance(record["ts"], float)
                self.assertTrue(record.get("ok", True), record)
                pending.append(record)

        def send(cmd, **fields):
            nonlocal ident
            ident += 1
            proc.stdin.write(json.dumps(dict(id=ident, cmd=cmd, **fields),
                                        ensure_ascii=False) + "\n")
            proc.stdin.flush()
            expect(id=ident, ok=True)

        try:
            send("ping")
            send("start", aec="auto", micMuted=False)
            expect(event="ready", aecMode="software", sttEngine="mock", ttsEngine="mock")
            expect(event="audio.level", rms=0)
            send("speak", responseId="r1", sentence="正在帮你打开浏览器。")
            expect(event="tts.started", responseId="r1", sentence="正在帮你打开浏览器。")
            send("stop_speaking", responseId="r1", reason="interrupted")
            expect(event="tts.stopped", responseId="r1", reason="interrupted")
            send("set_mic_muted", muted=True)
            send("simulate_utterance", text="静音")
            send("set_mic_muted", muted=False)
            send("suppress_typing", durationMs=250)
            send("simulate_utterance", text="敲击误触", durationMs=180)
            time.sleep(0.28)
            send("simulate_utterance", text="打开浏览器", durationMs=240)
            start = expect(event="vad.speech_started", itemId="u1")
            warm = expect(event="vad.warmup_140ms", itemId="u1")
            self.assertGreaterEqual(warm["ts"] - start["ts"], 0.135)
            expect(event="vad.speech_stopped", itemId="u1", durationMs=240)
            expect(event="transcript.final", itemId="u1", text="打开浏览器", inferMs=0.0)
            send("shutdown")
            self.assertEqual(proc.wait(timeout=3), 0)
            self.assertEqual(proc.stderr.read(), "")
        finally:
            if proc.poll() is None:
                proc.kill()
                proc.wait()
            reader.join()
            proc.stdin.close()
            proc.stdout.close()
            proc.stderr.close()

    def test_typing_suppression_gate(self):
        class FakeVad:
            def __init__(self):
                self.frames = []
                self.speech = False

            def accept_waveform(self, frame):
                self.frames.append(frame.copy())
                self.speech = float(np.max(np.abs(frame))) > 0.05

            def is_speech_detected(self):
                return self.speech

            def empty(self):
                return True

        daemon = Daemon(mock=False)
        daemon.vad = FakeVad()
        daemon.tts = Mock()
        loud = np.full(512, 0.25, dtype=np.float32)

        # Idle + typing suppression -> zero silence frame fed to VAD, no speech_started
        daemon.command({"cmd": "suppress_typing", "durationMs": 500})
        daemon.process(loud, 0)
        self.assertIsNone(daemon.item)
        np.testing.assert_array_equal(daemon.vad.frames[-1], np.zeros_like(loud))

        # Active speech + typing suppression -> never interrupts ongoing speech
        daemon.suppress_until = 0.0
        daemon.process(loud, 0)
        self.assertEqual(daemon.item, "u1")
        daemon.command({"cmd": "suppress_typing", "durationMs": 500})
        daemon.process(loud, 0)
        np.testing.assert_array_equal(daemon.vad.frames[-1], loud)


if __name__ == "__main__":
    unittest.main(verbosity=2)
