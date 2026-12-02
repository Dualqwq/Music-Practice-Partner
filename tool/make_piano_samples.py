"""Prepare offline reference keys from Salamander Grand Piano V3, velocity 8.

Input: Samples/ from sfzinstruments/SalamanderGrandPiano, revision
3382bf9496bba2486f5ab0de55a264d1dfc38404 (Alexander Holm, CC BY 3.0).
Run: python tool/make_piano_samples.py PATH_TO_SAMPLES --ffmpeg PATH_TO_FFMPEG
The application reads little-endian mono PCM16 at 32 kHz.
"""
import argparse
import subprocess
from pathlib import Path

import numpy as np
from scipy import fft, signal


RATE = 32000
# Five seconds held at the fastest possible transposition, plus interpolation.
FRAMES = 6 * RATE
ROOT = Path(__file__).resolve().parents[1]


def estimate_tuning(samples, nominal):
    """A softly struck bass key sometimes has almost no recorded first partial."""
    body = samples[int(.06 * RATE):int(.74 * RATE)]
    size = 1 << 19
    spectrum = abs(fft.rfft(body * np.hanning(len(body)), n=size))
    estimates = []
    for harmonic in range(1, 7):
        expected = nominal * harmonic
        if expected * 1.05 > RATE * .45:
            break
        low, high = (round(expected * scale * size / RATE) for scale in (.953, 1.049))
        i = low + np.argmax(spectrum[low:high + 1])
        left, center, right = np.log(np.maximum(spectrum[i-1:i+2], 1e-15))
        offset = .5 * (left - right) / (left - 2 * center + right)
        estimates.append((spectrum[i], (i + offset) * RATE / size / harmonic))
    threshold = max(level for level, _ in estimates) * .25
    return next(hz for level, hz in estimates if level >= threshold)


def render_recording(source, nominal):
    # Keep a little air before the hammer strike. The original files have
    # different amounts of silence at their heads.
    blocks = source[:RATE // 64 * 64].reshape(-1, 64)
    levels = np.sqrt(np.mean(blocks**2, axis=1))
    start = max(0, 64 * int(np.argmax(levels > levels.max() * .015)) - 64)
    source = source[start:]
    samples = np.arange(FRAMES)
    time = samples / RATE
    recorded = np.interp(samples * nominal / estimate_tuning(source, nominal),
                         np.arange(len(source)), source, right=0)

    # Recover the evolving strength of each string partial from the real note.
    # A stretched or beating unison retains its changing loudness, while the
    # reference partials themselves sound at exact multiples of the target.
    window = max(768, round(5 * RATE / nominal))
    hop = 160
    frequencies, times, spectrum = signal.stft(
        recorded, fs=RATE, nperseg=window, noverlap=window-hop,
        nfft=fft.next_fast_len(3 * window))
    levels = []
    phases = []
    phase_slice = slice(int(.045 * RATE), int(.12 * RATE))
    phase_window = np.hanning(len(time[phase_slice])) * recorded[phase_slice]
    for partial in range(1, min(36, int(13200 / nominal)) + 1):
        hz = nominal * partial
        band = np.abs(frequencies - hz) < .38 * nominal
        levels.append(2 * np.max(np.abs(spectrum[band]), axis=0))
        phases.append(np.angle(np.dot(phase_window, np.exp(-2j*np.pi*hz*time[phase_slice]))))
    levels = np.array(levels)
    energy = np.linalg.norm(levels, axis=0)
    levels[0] = np.maximum(levels[0], .30 * energy)

    # A quiet, slowly decaying sustain uses this key's own spectral balance.
    # This keeps even the short top-string recordings audible for a five-second reference.
    held = levels[:, (times >= .25) & (times <= .5)].mean(axis=1)
    held *= .075 * energy.max() / np.linalg.norm(held)
    tail = np.clip((times - .12) / .2, 0, 1) * np.exp(-times / 9)
    levels = np.hypot(levels, held[:, None] * tail)
    body = np.zeros(FRAMES)
    for order, (level, phase) in enumerate(zip(levels, phases), 1):
        body += np.interp(time, times, level) * np.cos(2*np.pi*nominal*order*time + phase)

    blend = np.clip((time - .035) / .065, 0, 1)
    blend = blend**2 * (3 - 2*blend)
    note = recorded * (1 - blend) + body * blend
    note *= np.minimum(1, time / .0015)
    attack_rms = np.sqrt(np.mean(note[int(.03*RATE):int(.19*RATE)]**2))
    gain = min(.82 / np.max(np.abs(note)), .16 / attack_rms)
    return np.round(note * gain * 32767).astype('<i2')


def main():
    args = argparse.ArgumentParser()
    args.add_argument('samples', type=Path)
    args.add_argument('--ffmpeg', default='ffmpeg')
    options = args.parse_args()
    output = ROOT / 'assets' / 'piano'
    output.mkdir(exist_ok=True)
    for midi in range(24, 109, 3):
        name = ('C', 'D#', 'F#', 'A')[midi % 12 // 3] + str(midi // 12 - 1)
        source = options.samples / (name + 'v8.flac')
        raw = subprocess.check_output([options.ffmpeg, '-v', 'error', '-i', str(source),
            '-t', '7', '-af', 'aresample=32000:cutoff=0.83', '-ac', '1', '-ar', str(RATE),
            '-f', 'f32le', '-'])
        samples = np.frombuffer(raw, dtype='<f4').astype(np.float64)
        note = render_recording(samples, 440 * 2**((midi - 69) / 12))
        (output / f'{midi}.pcm').write_bytes(note.tobytes())
    print('Prepared 29 calibrated Salamander piano keys.')


if __name__ == '__main__':
    main()
