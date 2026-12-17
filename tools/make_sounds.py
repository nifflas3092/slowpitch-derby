"""Generates the 16-bit style sound effects and music in audio/.
Run: python3 tools/make_sounds.py   (needs numpy, and ffmpeg for the music .ogg)"""
import numpy as np, wave, os, subprocess
SR = 22050
rng = np.random.default_rng(7)
out = os.path.join(os.path.dirname(__file__), "..", "audio")

def save(name, x, peak=0.9):
    x = np.clip(x / (np.max(np.abs(x)) + 1e-9) * peak, -1, 1)
    with wave.open(os.path.join(out, name), "wb") as w:
        w.setnchannels(1); w.setsampwidth(2); w.setframerate(SR)
        w.writeframes((x * 32767).astype(np.int16).tobytes())

def t(d): return np.arange(int(SR * d)) / SR
def sq(f, tt, duty=0.5):
    ph = np.cumsum(np.broadcast_to(f, tt.shape) / SR) % 1.0
    return np.where(ph < duty, 1.0, -1.0)
def tri(f, tt):
    ph = np.cumsum(np.broadcast_to(f, tt.shape) / SR) % 1.0
    return 4 * np.abs(ph - 0.5) - 1
def lfsr_noise(n, period=1):
    # chunky console-style noise: hold each random value for `period` samples
    v = rng.choice([-1.0, 1.0], size=n // period + 1)
    return np.repeat(v, period)[:n]
def crush(x, levels=16):
    return np.round(x * levels) / levels

# Bat crack: hard noise hit + bright descending square chirp
tt = t(0.4)
crack = lfsr_noise(tt.size, 1) * np.exp(-tt * 40) + 0.6 * sq(2600 * np.exp(-tt * 6), tt, 0.25) * np.exp(-tt * 12)
save("crack.wav", crush(crack))

# Weak contact
tt = t(0.22)
save("thud.wav", crush(lfsr_noise(tt.size, 6) * np.exp(-tt * 28) + 0.5 * sq(300 * np.exp(-tt * 4), tt) * np.exp(-tt * 20)))

# Swing whoosh: noise sweep
tt = t(0.25)
env = np.sin(np.pi * tt / 0.25) ** 2
save("whoosh.wav", crush(lfsr_noise(tt.size, 3) * env * 0.6), 0.6)

# Glove pop
tt = t(0.12)
save("pop.wav", crush(lfsr_noise(tt.size, 4) * np.exp(-tt * 50) + 0.4 * sq(180, tt) * np.exp(-tt * 40)))

# Crowd roar: grainy noise swell
tt = t(2.4)
n = lfsr_noise(tt.size, 2) * 0.5 + lfsr_noise(tt.size, 7) * 0.5
env = np.minimum(tt / 0.3, 1) * np.exp(-np.maximum(tt - 1.0, 0) * 1.8) * (1 + 0.3 * np.sin(2 * np.pi * 6 * tt))
save("cheer.wav", crush(n * env), 0.55)

# Home run fanfare: quick major arpeggio, then a held note
def note(n): return 440.0 * 2 ** ((n - 69) / 12)
seq = [(72, .08), (76, .08), (79, .08), (84, .08), (79, .08), (84, .40)]
parts = []
for n, d in seq:
    tt = t(d)
    parts.append((sq(note(n), tt, 0.25) * 0.6 + sq(note(n - 12), tt, 0.5) * 0.3) * np.minimum(1, (d - tt) * 40))
save("fanfare.wav", crush(np.concatenate(parts)), 0.7)

# UI blip
tt = t(0.09)
save("blip.wav", crush(sq(np.where(tt < 0.04, 988, 1319), tt, 0.25) * 0.5), 0.5)

# Out: two falling square tones
tt = t(0.36)
save("out.wav", crush(sq(np.where(tt < 0.18, 392, 262), tt, 0.5) * np.exp(-tt * 3) * 0.4), 0.5)

# Background music: an original 16-bar chiptune loop at 132 bpm
bpm = 132; beat = 60 / bpm; step = beat / 2      # eighth notes
# chord roots per bar (C, Am, F, G) x4 with a lift at the end
prog = [60, 57, 53, 55, 60, 57, 53, 55, 65, 64, 62, 67, 60, 57, 62, 67]
lead_pat = [0, 4, 7, 12, 7, 4, 9, 7]            # arpeggio-ish melody shape over each chord
mel = [
    [12, None, 11, 12, 16, None, 14, 12], [9, None, 12, 16, 14, None, 12, 9],
    [9, 12, 16, None, 17, 16, 14, 12], [11, None, 14, None, 19, 17, 14, 11],
]
total_steps = len(prog) * 8
n = int(SR * step * total_steps)
song = np.zeros(n)
tt_step = t(step)
for bar, root in enumerate(prog):
    minor = root in (57, 64, 62)
    third = 3 if minor else 4
    for s in range(8):
        i0 = int((bar * 8 + s) * step * SR)
        seg = slice(i0, i0 + tt_step.size)
        env = np.minimum(1, (step - tt_step) * 30) * np.exp(-tt_step * 3)
        # bass: root on beats, octave on offbeats (triangle)
        b = root - 24 + (12 if s % 2 else 0)
        song[seg] += tri(note(b), tt_step) * 0.35 * env
        # lead melody (square 25%)
        m = mel[bar % 4][s]
        if m is not None:
            pitch = root + m - (0 if bar % 8 < 4 else -2 if False else 0)
            song[seg] += sq(note(pitch), tt_step, 0.25) * 0.16 * env
        # harmony arpeggio (square 12.5%), quiet
        h = root + [0, third, 7, 12][s % 4]
        song[seg] += sq(note(h), tt_step, 0.125) * 0.06 * env
        # drums: kick on 0 and 4, snare on 2 and 6, hats on odd steps
        dk = np.exp(-tt_step * 30)
        if s in (0, 4):
            song[seg] += sq(120 * np.exp(-tt_step * 25) + 40, tt_step) * 0.3 * dk
        if s in (2, 6):
            song[seg] += lfsr_noise(tt_step.size, 2) * 0.22 * np.exp(-tt_step * 20)
        if s % 2 == 1:
            song[seg] += lfsr_noise(tt_step.size, 1) * 0.06 * np.exp(-tt_step * 60)
song = crush(song / np.max(np.abs(song)) * 0.8, 64)
tmp = os.path.join(out, "_music.wav")
save("_music.wav", song, 0.8)
subprocess.run(["ffmpeg", "-loglevel", "error", "-y", "-i", tmp, "-c:a", "libvorbis", "-q:a", "3", os.path.join(out, "music.ogg")], check=True)
os.remove(tmp)
print("ok", round(n / SR, 1), "s of music")
