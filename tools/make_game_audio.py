"""Synthesises the game-wide sound effects and ambience (mono Vorbis) with numpy. No samples needed.
Run:  python tools/make_game_audio.py <out_dir>
Loops use circular FFT filtering and integer-cycle modulation so they wrap seamlessly.
"""
import sys, os
import numpy as np
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import audio_synth as A
from audio_synth import SR, t_axis, filt, env_ad, add_at, norm, fade_edges

OUT = sys.argv[1] if len(sys.argv) > 1 else "."
rng = np.random.default_rng(1944)
TAU = 2 * np.pi


def noise(n):
    return rng.standard_normal(n)


def chirp(sec, f0, f1, tau, amp=1.0, glide=0.35):
    return A.chirp(rng, sec, f0, f1, tau, amp, glide)


def save(name, x):
    A.save(OUT, name, x)


def sweep_noise(sec, bands, weights_fn):
    """Noise whose spectrum moves between band-passed copies; weights_fn(t) -> one weight per band."""
    n = int(SR * sec)
    t = np.arange(n) / SR
    base = noise(n)
    outs = [filt(base, lo=lo, hi=hi) for lo, hi in bands]
    w = weights_fn(t)
    return sum(o * wi for o, wi in zip(outs, w))


def hump(sec, power=2.0):
    t = t_axis(sec)
    return np.sin(np.pi * np.clip(t / sec, 0, 1)) ** power


def bell(f, sec, tau, amp=1.0, partials=((1, 1.0), (2.0, 0.4), (3.01, 0.2), (4.2, 0.08))):
    t = t_axis(sec)
    y = sum(a * np.sin(TAU * f * k * t) for k, a in partials)
    return amp * y * env_ad(len(t), 0.004, tau)


# ============================================================ portals / gun
def portal_fire(name, f_lo, f_hi):
    sec = 0.6
    n = int(SR * sec)
    t = t_axis(sec)
    f = f_lo * (f_hi / f_lo) ** np.clip(t / 0.18, 0, 1)
    ph = TAU * np.cumsum(f) / SR
    zap = np.sin(ph + 2.2 * np.sin(ph * 0.5)) * env_ad(n, 0.003, 0.14)
    crack = filt(noise(n), lo=3000) * env_ad(n, 0.001, 0.05) * (rng.random(n) > 0.65)
    thump = chirp(sec, 150, 48, 0.09, 0.9)
    shim = np.sin(TAU * f_hi * 1.5 * t) * np.exp(-t / 0.22) * (0.6 + 0.4 * np.sin(TAU * 31 * t)) * 0.18
    save(name, fade_edges(norm(zap * 0.8 + crack * 0.5 + thump * 0.7 + shim)))


portal_fire("portal_fire_a", 380, 2300)
portal_fire("portal_fire_b", 300, 1800)

# portal opening: swirling whoosh, sub thump, shimmering chord
sec = 1.1
n = int(SR * sec)
t = t_axis(sec)
sw = sweep_noise(sec, [(150, 600), (500, 2200), (1800, 7000)],
                 lambda t: [np.clip(1 - t / 0.5, 0, 1), np.clip(1 - np.abs(t - 0.5) / 0.4, 0, 1), np.clip((t - 0.3) / 0.6, 0, 1)])
sw = sw * hump(sec, 1.6)
chord = sum(np.sin(TAU * f * t + 1.2 * np.sin(TAU * 5 * t)) for f in (330, 495, 662)) * np.exp(-t / 0.45) * (0.7 + 0.3 * np.sin(TAU * 9 * t))
x = norm(sw) * 0.8 + 0.22 * norm(chord) + chirp(sec, 95, 40, 0.15, 0.8)
save("portal_open", fade_edges(norm(x)))

# portal closing: falling sweep and a soft pop
sec = 0.8
n = int(SR * sec)
t = t_axis(sec)
sw = sweep_noise(sec, [(150, 600), (500, 2200), (1800, 7000)],
                 lambda t: [np.clip((t - 0.1) / 0.4, 0, 1), np.clip(1 - np.abs(t - 0.25) / 0.3, 0, 1), np.clip(1 - t / 0.3, 0, 1)])
sw *= hump(sec, 1.2)
fall = chirp(sec, 1000, 110, 0.18, 0.8, 0.6)
pop = chirp(sec, 300, 90, 0.04, 0.6) 
x = norm(sw) * 0.6 + fall * 0.8
add_at(x, pop, 0.42)
save("portal_close", fade_edges(norm(x)))

# portal clear (R): three falling chimes
sec = 1.0
x = np.zeros(int(SR * sec))
for i, f in enumerate((988, 740, 494)):
    add_at(x, bell(f, 0.6, 0.18, 0.9), i * 0.11)
x += 0.4 * norm(sweep_noise(sec, [(600, 3000)], lambda t: [np.exp(-t / 0.25)]))
save("portal_clear", fade_edges(norm(x)))

# stepping through a portal: whoosh with a doppler-ish dip and a low whoomp
sec = 0.9
n = int(SR * sec)
t = t_axis(sec)
sw = sweep_noise(sec, [(200, 900), (700, 3500)], lambda t: [np.clip(1 - t / 0.45, 0, 1) + 0.3, np.clip(np.sin(np.pi * t / 0.6), 0, 1)])
sw *= hump(sec, 1.5)
x = norm(sw) * 0.8 + chirp(sec, 140, 55, 0.12, 0.7)
f = 900 * np.exp(-t / 0.25) + 220
x += 0.18 * np.sin(TAU * np.cumsum(f) / SR) * hump(sec, 2)
save("portal_traverse", fade_edges(norm(x)))

# portal ambient hum (4 s loop)
sec = 4.0
n = int(SR * sec)
t = t_axis(sec)
x = np.zeros(n)
for f, a in ((110, 1.0), (165, 0.6), (220, 0.5), (330, 0.25)):
    x += a * np.sin(TAU * (f * t + 0.004 * f * np.sin(TAU * 2 * t / sec * 1.0 * 1)) + 0.5 * np.sin(TAU * 3 * t / sec * 1))
shimmer = filt(noise(n), lo=2000, hi=6500) * (0.5 + 0.5 * np.sin(TAU * 3 * t / sec)) * 0.25
save("portal_hum", norm(norm(x) + shimmer, 0.7))

# bolt hitting a wall
sec = 0.4
n = int(SR * sec)
x = filt(noise(n), lo=1500) * env_ad(n, 0.001, 0.04) * 0.8
x += chirp(sec, 700, 140, 0.07, 0.9) + chirp(sec, 90, 45, 0.1, 0.7)
x += 0.3 * filt(noise(n), lo=4000) * env_ad(n, 0.001, 0.12) * (rng.random(n) > 0.8)
save("bolt_impact", fade_edges(norm(x)))

# K-44 coil spin-up whine
sec = 0.9
n = int(SR * sec)
t = t_axis(sec)
f = np.where(t < 0.22, 380 + (1500 - 380) * (t / 0.22) ** 1.5, 1500 - (1500 - 520) * np.clip((t - 0.22) / 0.68, 0, 1))
ph = TAU * np.cumsum(f) / SR
x = (np.sin(ph) + 0.35 * np.sin(2 * ph) + 0.12 * np.sin(3 * ph)) * hump(sec, 0.9) * np.exp(-t / 0.7)
x += 0.1 * filt(noise(n), lo=1500, hi=5000) * hump(sec, 1.4)
save("k44_whine", fade_edges(norm(x, 0.6)))

# polite AI chime when both portals link up
sec = 1.5
x = np.zeros(int(SR * sec))
add_at(x, bell(659.3, 1.2, 0.35, 0.8), 0.0)
add_at(x, bell(987.8, 1.2, 0.45, 0.7), 0.16)
add_at(x, bell(1318.5, 1.2, 0.5, 0.35), 0.34)
save("svea_chime", fade_edges(norm(x, 0.7)))


# ============================================================ movement
def step_concrete(name):
    sec = 0.3
    n = int(SR * sec)
    thud = chirp(sec, rng.uniform(110, 150), rng.uniform(50, 70), rng.uniform(0.04, 0.06), 0.9)
    click = filt(noise(n), lo=rng.uniform(700, 1100), hi=rng.uniform(3000, 4500)) * env_ad(n, 0.0008, 0.018)
    room = filt(noise(n), lo=250, hi=1400) * env_ad(n, 0.01, 0.1) * 0.12
    save(name, fade_edges(norm(thud * 0.8 + click * 0.6 + room, 0.7)))


def step_snow(name):
    sec = 0.38
    n = int(SR * sec)
    t = t_axis(sec)
    grains = noise(n) * (rng.random(n) > rng.uniform(0.82, 0.9))
    crunch = filt(grains, lo=900, hi=7000) * np.minimum(t / 0.012, 1) * np.exp(-t / 0.09)
    soft = filt(noise(n), lo=300, hi=1800) * env_ad(n, 0.012, 0.08) * 0.35
    thud = chirp(sec, 100, 55, 0.06, 0.5)
    save(name, fade_edges(norm(norm(crunch) * 0.8 + soft + thud * 0.4, 0.65)))


for i in range(1, 4):
    step_concrete(f"step_concrete_{i}")
    step_snow(f"step_snow_{i}")

# jump (cloth + breath) and landings
sec = 0.3
n = int(SR * sec)
x = filt(noise(n), lo=400, hi=2600) * hump(sec, 1.5) * 0.6 + chirp(sec, 120, 70, 0.06, 0.3)
save("jump", fade_edges(norm(x, 0.5)))

sec = 0.45
n = int(SR * sec)
x = chirp(sec, 105, 42, 0.11, 1.0) + 0.5 * filt(noise(n), lo=300, hi=2800) * env_ad(n, 0.001, 0.05)
x += 0.15 * filt(noise(n), lo=1200, hi=6000) * env_ad(n, 0.005, 0.15)
save("land_concrete", fade_edges(norm(x, 0.8)))

sec = 0.5
n = int(SR * sec)
t = t_axis(sec)
grains = noise(n) * (rng.random(n) > 0.8)
x = 0.8 * norm(filt(grains, lo=700, hi=6000)) * np.minimum(t / 0.01, 1) * np.exp(-t / 0.14)
x += chirp(sec, 90, 45, 0.1, 0.6) + 0.3 * filt(noise(n), lo=200, hi=1200) * env_ad(n, 0.01, 0.15)
save("land_snow", fade_edges(norm(x, 0.7)))

# ============================================================ ambience loops
# hydro plant room tone (8 s)
sec = 8.0
n = int(SR * sec)
t = t_axis(sec)
rum = norm(filt(noise(n), hi=130, order=2)) * (0.8 + 0.2 * np.sin(TAU * 2 * t / sec + 0.6))
hum = 0.10 * np.sin(TAU * 50 * t) + 0.06 * np.sin(TAU * 100 * t + 1.1) + 0.03 * np.sin(TAU * 150 * t + 2.0)
air = filt(noise(n), lo=500, hi=1100) * (0.5 + 0.5 * np.sin(TAU * 3 * t / sec + 1.0)) * 0.12
save("room_tone", norm(rum + hum + norm(air) * 0.12, 0.6))

# wind with slow gusts (10 s)
sec = 10.0
n = int(SR * sec)
t = t_axis(sec)
gust = 0.5 + 0.5 * np.sin(TAU * 1 * t / sec) * 0.6 + 0.3 * np.sin(TAU * 3 * t / sec + 1.7) + 0.2 * np.sin(TAU * 7 * t / sec + 0.4)
gust = np.clip(gust, 0.1, 1.3)
body = norm(filt(noise(n), lo=120, hi=1500)) * gust
whistle = norm(filt(noise(n), lo=700, hi=1100, order=4)) * np.clip(gust - 0.5, 0, 1) ** 2 * (0.7 + 0.3 * np.sin(TAU * 11 * t / sec))
save("wind_loop", norm(body + 0.25 * whistle, 0.7))

# turbine hum (6 s): fundamental + harmonics, blade-pass beating, water rush
sec = 6.0
n = int(SR * sec)
t = t_axis(sec)
x = np.sin(TAU * 62 * t) + 0.5 * np.sin(TAU * 124 * t + 0.7) + 0.3 * np.sin(TAU * 186 * t + 1.3) + 0.12 * np.sin(TAU * 310 * t)
x *= 1.0 + 0.3 * np.sin(TAU * 9 * t)
x = norm(x) + 0.3 * norm(filt(noise(n), hi=700))
save("turbine_hum", norm(x, 0.7))

# steam vent hiss (5 s)
sec = 5.0
n = int(SR * sec)
t = t_axis(sec)
hiss = norm(filt(noise(n), lo=1800, hi=9000)) * (0.8 + 0.2 * np.sin(TAU * 4 * t / sec + 0.3) * np.sin(TAU * 7 * t / sec))
puff = norm(filt(noise(n), hi=700)) * (0.5 + 0.5 * np.sin(TAU * 10 * t / sec)) * 0.25
save("steam_hiss", norm(hiss + puff, 0.6))

# ============================================================ one-shots: structure + ice
for name, sec, f0, f1 in (("metal_creak_1", 1.6, 170, 240), ("metal_creak_2", 2.2, 230, 150)):
    n = int(SR * sec)
    t = t_axis(sec)
    f = f0 + (f1 - f0) * (0.5 - 0.5 * np.cos(np.pi * t / sec)) + 12 * np.sin(TAU * 3 * t)
    ph = TAU * np.cumsum(f) / SR
    car = sum(np.sin(k * ph) / k for k in range(1, 8))
    stick = np.abs(filt(noise(n), hi=28))
    stick = stick / stick.max()
    x = filt(car * (0.25 + 0.75 * stick), hi=3200) * hump(sec, 1.3)
    save(name, fade_edges(norm(x, 0.6)))

sec = 1.0
n = int(SR * sec)
t = t_axis(sec)
x = sum(a * np.sin(TAU * f * t) * np.exp(-t / tau) for f, a, tau in ((310, 1, 0.3), (643, 0.7, 0.22), (1131, 0.5, 0.16), (1790, 0.3, 0.1), (2310, 0.2, 0.07)))
x += 0.6 * filt(noise(n), lo=1000, hi=6000) * env_ad(n, 0.0005, 0.01)
save("pipe_clank", fade_edges(norm(x, 0.75)))


def ice_tick(amp, f=None):
    n = int(SR * 0.25)
    f = f or rng.uniform(1800, 5200)
    return amp * (filt(noise(n), lo=f * 0.6) * env_ad(n, 0.0004, 0.006) + 0.6 * chirp(0.25, f, f * 0.25, 0.02))


for i in range(1, 4):
    n = int(SR * 0.7)
    x = np.zeros(n)
    add_at(x, ice_tick(1.0), 0.0)
    for k in range(rng.integers(2, 5)):
        add_at(x, ice_tick(rng.uniform(0.2, 0.5)), rng.uniform(0.03, 0.5))
    x += 0.35 * chirp(0.7, 700, 120, 0.12)
    save(f"ice_crack_{i}", fade_edges(norm(x, 0.8)))

# freezing over (3.5 s): crackle that thickens, shimmer, low groan
sec = 3.5
n = int(SR * sec)
t = t_axis(sec)
x = np.zeros(n)
for _ in range(46):
    at = sec * rng.random() ** 0.7 * 0.92
    add_at(x, ice_tick(rng.uniform(0.15, 0.7)), at)
shim = sum(np.sin(TAU * f * t + rng.random() * 6) for f in (2100, 2650, 3300, 4100)) * 0.05 * hump(sec, 1.2)
groan = norm(filt(noise(n), lo=60, hi=320)) * hump(sec, 1.0) * 0.35
save("ice_freeze", fade_edges(norm(x * 0.9 + shim + groan, 0.8)))

# thawing (3 s): sparser cracks, drips, groan
sec = 3.2
n = int(SR * sec)
t = t_axis(sec)
x = np.zeros(n)
for _ in range(20):
    add_at(x, ice_tick(rng.uniform(0.1, 0.55)), rng.uniform(0.0, sec - 0.3))
for _ in range(14):
    f0 = rng.uniform(800, 2200)
    add_at(x, chirp(0.15, f0, f0 * 1.9, 0.025, rng.uniform(0.15, 0.4)), rng.uniform(0.3, sec - 0.3))
groan = norm(filt(noise(n), lo=70, hi=260)) * hump(sec, 1.5) * 0.3
save("ice_thaw", fade_edges(norm(x + groan, 0.75)))

# a gust of snow wind when the snow level changes (2 s)
sec = 2.0
n = int(SR * sec)
x = sweep_noise(sec, [(150, 900), (600, 3500)], lambda t: [1 - np.clip(t / 2, 0, 1) * 0.6, np.clip(np.sin(np.pi * t / 2), 0, 1)])
x *= hump(sec, 1.8)
save("gust", fade_edges(norm(x, 0.6)))
