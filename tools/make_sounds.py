"""Generates the placeholder sound effects in audio/. Run: python3 tools/make_sounds.py"""
import numpy as np, wave, os
SR = 22050
rng = np.random.default_rng(7)
out = os.path.join(os.path.dirname(__file__), "..", "audio")

def save(name, x):
    x = np.clip(x / (np.max(np.abs(x)) + 1e-9) * 0.9, -1, 1)
    with wave.open(os.path.join(out, name), "wb") as w:
        w.setnchannels(1); w.setsampwidth(2); w.setframerate(SR)
        w.writeframes((x * 32767).astype(np.int16).tobytes())

def t(d): return np.arange(int(SR * d)) / SR

def lowpass(x, a):
    y = np.zeros_like(x); acc = 0.0
    for i, v in enumerate(x):
        acc += a * (v - acc); y[i] = acc
    return y

# Big crack: sharp noise transient + ringing aluminium-bat tones
tt = t(0.45)
crack = rng.normal(size=tt.size) * np.exp(-tt * 60)
ring = sum(np.sin(2*np.pi*f*tt) * np.exp(-tt*k) for f, k in [(1850, 9), (2730, 12), (4100, 16)])
save("crack.wav", crack * 1.2 + ring * 0.5)

# Weak contact: duller thunk
tt = t(0.25)
save("thud.wav", lowpass(rng.normal(size=tt.size), 0.15) * np.exp(-tt * 30) + np.sin(2*np.pi*420*tt) * np.exp(-tt*25) * 0.6)

# Swing whoosh
tt = t(0.3)
env = np.sin(np.pi * tt / 0.3) ** 2
save("whoosh.wav", lowpass(rng.normal(size=tt.size), 0.08) * env)

# Glove pop (catch / strike)
tt = t(0.15)
save("pop.wav", lowpass(rng.normal(size=tt.size), 0.3) * np.exp(-tt * 45))

# Crowd cheer: band-limited noise with swelling envelope and chatter
tt = t(2.6)
n = lowpass(rng.normal(size=tt.size), 0.25) - lowpass(rng.normal(size=tt.size), 0.02)
chatter = 1 + 0.35 * np.sin(2*np.pi*7*tt + rng.normal(size=tt.size).cumsum()*0.002)
env = np.minimum(tt / 0.35, 1) * np.exp(-np.maximum(tt - 1.2, 0) * 1.6)
save("cheer.wav", n * chatter * env)

# UI blip
tt = t(0.12)
save("blip.wav", np.sin(2*np.pi*(880 + 900*tt)*tt) * np.exp(-tt*25))

# Out buzzer-ish (soft, two descending tones)
tt = t(0.4)
f = np.where(tt < 0.2, 330, 247)
save("out.wav", np.sign(np.sin(2*np.pi*f*tt)) * 0.3 * np.exp(-tt*4))
print("ok")
