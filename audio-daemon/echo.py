"""Mono partitioned block frequency-domain adaptive echo cancellation."""
import sys
from threading import Lock

import numpy as np


def detect_macos_voice_processing():
    """Check for an accessible voice processing API. Activation can still fail."""
    if sys.platform != "darwin":
        return False
    try:
        from AVFoundation import AVAudioInputNode
        return hasattr(AVAudioInputNode, "setVoiceProcessingEnabled_error_")
    except (ImportError, OSError):
        return False


class EchoFilter:
    def __init__(self, rate=16000, block=128, partitions=16):
        self.rate = rate
        self.block = block
        self._lock = Lock()
        self._queue = np.empty(0, np.float32)
        self._previous = np.zeros(block)
        self._x = np.zeros((partitions, block + 1), complex)
        self._foreground = np.zeros_like(self._x)
        self._background = np.zeros_like(self._x)
        self._pending = np.zeros((2, block))
        self._used = 0

    def played(self, samples, rate):
        """Queue playback PCM, converting its sample clock to the mic rate."""
        x = np.asarray(samples, dtype=np.float32).reshape(-1)
        if rate <= 0:
            raise ValueError("Invalid sample rate")
        if rate != self.rate and x.size:
            x = np.interp(np.arange(0, len(x), rate / self.rate),
                          np.arange(len(x)), x).astype(np.float32)
        with self._lock:
            self._queue = np.concatenate((self._queue, x))

    def reference(self, count):
        result = np.zeros(count, np.float32)
        with self._lock:
            n = min(count, self._queue.size)
            result[:n] = self._queue[:n]
            self._queue = self._queue[n:]
        return result

    def clear_playback(self):
        with self._lock:
            self._queue = np.empty(0, np.float32)

    def clean(self, heard, reference):
        mic, ref = np.asarray(heard), np.asarray(reference)
        if mic.ndim != 1 or mic.shape != ref.shape:
            raise ValueError("Expected matching mono buffers")
        out = np.empty(mic.size, np.float32)
        # Return partial hops immediately, committing adaptation only once.
        pos = 0
        while pos < mic.size:
            start = self._used
            n = min(self.block - start, mic.size - pos)
            end = start + n
            self._pending[0, start:end] = mic[pos:pos+n]
            self._pending[1, start:end] = ref[pos:pos+n]
            out[pos:pos+n] = self._filter(end == self.block)[start:end]
            self._used = end % self.block
            pos += n
        return out

    def _filter(self, commit):
        b = self.block
        mic, ref = self._pending
        if not self._used:
            self._x[1:] = self._x[:-1]
        self._x[0] = np.fft.rfft(np.concatenate((self._previous, ref)))
        error = mic - np.fft.irfft((self._foreground * self._x).sum(axis=0))[b:]
        if not commit:
            return error
        self._previous[:] = ref
        power = (np.abs(self._x) ** 2).sum(axis=0)
        if power.max() < 1e-10:
            return error

        # Only promote a better shadow filter. Near-end speech can perturb
        # adaptation without immediately corrupting the audible estimate.
        shadow = mic - np.fft.irfft((self._background * self._x).sum(axis=0))[b:]
        fg, bg = error @ error, shadow @ shadow
        if bg < 0.9 * fg:
            self._foreground[:] = self._background
        elif bg > 2 * fg:
            self._background[:] = self._foreground
            shadow = error

        spectrum = np.fft.rfft(np.concatenate((np.zeros(b), shadow)))
        gradient = self._x.conj() * (spectrum / (power + 1e-6))
        # Constrain each partition to a causal b-tap impulse response.
        taps = np.fft.irfft(gradient)
        taps[:, b:] = 0
        self._background += 0.85 * np.fft.rfft(taps)
        return error
