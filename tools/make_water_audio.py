"""Synthesises the water sound effects (mono 16-bit WAV) with numpy. No samples needed.
Run:  python tools/make_water_audio.py <out_dir>
Loops (underwater_loop, lap_loop) are made with circular FFT filtering and integer-cycle LFOs,
so they wrap around seamlessly.
"""
import sys, os
import numpy as np
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import audio_synth as A
from audio_synth import SR, t_axis, filt, env_ad, add_at, norm, fade_edges

OUT = sys.argv[1] if len(sys.argv) > 1 else "."
os.makedirs(OUT, exist_ok=True)
rng = np.random.default_rng(44)






def noise(n):
    return rng.standard_normal(n)




def chirp(sec, f0, f1, tau, amp=1.0):
    return A.chirp(rng, sec, f0, f1, tau, amp)




def blend_lp(x, cutoffs, env):
    """Noise whose brightness falls over time: crossfade between progressively darker versions."""
    outs = [filt(x, hi=c) for c in cutoffs]
    n = len(x)
    pos = np.linspace(0, len(cutoffs) - 1, n)
    y = np.zeros(n)
    for i, o in enumerate(outs):
        w = np.clip(1.0 - np.abs(pos - i), 0.0, 1.0)
        y += o * w
    return y * env


def droplets(dst, count, t0, t1, amp, f_lo=900, f_hi=2400):
    for _ in range(count):
        f0 = rng.uniform(f_lo, f_hi)
        add_at(dst, chirp(0.12, f0, f0 * rng.uniform(1.5, 2.2), rng.uniform(0.012, 0.03), amp * rng.uniform(0.4, 1.0)),
               rng.uniform(t0, t1))






def save(name, x):
    A.save(OUT, name, x)


# ---- body hits the water: crash of noise that darkens, a low gloop, scattered droplets ----
def splash(sec, tau, cutoffs, gloop, drips, seed_gain=1.0):
    n = int(SR * sec)
    x = blend_lp(noise(n), cutoffs, env_ad(n, 0.004, tau))
    x = norm(filt(x, lo=120)) * 0.8
    if gloop:
        add_at(x, chirp(0.5, 210, 70, 0.12, 0.55), 0.01)
    d = np.zeros(n)
    droplets(d, drips, 0.12, sec - 0.15, 0.22)
    return fade_edges(norm(x + d) * seed_gain)


save("splash_big", splash(1.1, 0.20, [9000, 3500, 1200, 500], True, 9))
save("splash_small", splash(0.6, 0.09, [7000, 2500, 900], False, 4, 0.8))

# ---- a swimming stroke: a swish of water plus a little gurgle ----
n = int(SR * 0.8)
t = t_axis(0.8)
hump = np.sin(np.pi * np.clip(t / 0.8, 0, 1)) ** 2.0
sw = filt(noise(n), lo=250, hi=2600) * hump
gur = filt(noise(n), lo=150, hi=700) * (0.6 + 0.4 * np.sin(2 * np.pi * 23 * t)) * hump
sw = norm(sw + gur * 0.7) * 0.7
d = np.zeros(n)
droplets(d, 3, 0.3, 0.7, 0.14, 700, 1800)
save("swim_stroke", fade_edges(norm(sw + d)))

# ---- single drip into water ----
n = int(SR * 0.45)
x = chirp(0.45, 650, 1500, 0.07, 0.9)
x += 0.25 * chirp(0.45, 1300, 3000, 0.04, 0.5)
x += 0.15 * filt(noise(n), lo=2000, hi=6000) * env_ad(n, 0.001, 0.01)
save("drip", fade_edges(norm(x)))

# ---- bubbles escaping (submerging) ----
n = int(SR * 1.4)
x = np.zeros(n)
for i in range(16):
    f0 = rng.uniform(350, 1300)
    add_at(x, chirp(0.2, f0, f0 * rng.uniform(1.8, 2.8), rng.uniform(0.02, 0.06), rng.uniform(0.3, 1.0)),
           rng.uniform(0.0, 1.15) ** 1.2)
x += 0.2 * filt(noise(n), lo=200, hi=1500) * env_ad(n, 0.01, 0.25)
save("bubbles", fade_edges(norm(x)))

# ---- underwater ambience (loops): muffled rumble, slow swell, sparse bubbles ----
sec = 6.0
n = int(SR * sec)
t = t_axis(sec)
rum = filt(noise(n), hi=260, order=2)
rum = norm(rum) * (0.75 + 0.25 * np.sin(2 * np.pi * (t / sec) * 2 + 1.0))
hiss = filt(noise(n), lo=500, hi=1400) * (0.5 + 0.5 * np.sin(2 * np.pi * (t / sec) * 3))
x = rum + 0.12 * norm(hiss) + 0.10 * np.sin(2 * np.pi * 55 * t)
b = np.zeros(n)
for _ in range(7):
    f0 = rng.uniform(300, 900)
    add_at(b, chirp(0.2, f0, f0 * 2.2, 0.04, rng.uniform(0.15, 0.35)), rng.uniform(0.1, sec - 0.3))
save("underwater_loop", norm(x + b, 0.8))

# ---- gentle lapping at the pit edge (loops) ----
sec = 8.0
n = int(SR * sec)
t = t_axis(sec)
base = filt(noise(n), lo=180, hi=1500)
lap = 0.45 + 0.55 * np.sin(2 * np.pi * (t / sec) * 5) ** 2
lap2 = 0.6 + 0.4 * np.sin(2 * np.pi * (t / sec) * 8 + 2.0)
x = norm(base) * lap * lap2
x += 0.25 * norm(filt(noise(n), lo=2500, hi=7000)) * lap ** 3
b = np.zeros(n)
for _ in range(10):
    f0 = rng.uniform(700, 1800)
    add_at(b, chirp(0.15, f0, f0 * 1.8, 0.02, rng.uniform(0.08, 0.2)), rng.uniform(0.1, sec - 0.3))
save("lap_loop", norm(x + b, 0.7))
