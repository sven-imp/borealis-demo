"""Small numpy synthesis toolkit shared by make_water_audio.py and make_game_audio.py."""
import os, subprocess, wave
import numpy as np

SR = 32000


def t_axis(sec):
    return np.arange(int(SR * sec)) / SR


def filt(x, lo=None, hi=None, order=3):
    """Smooth band limiting in the frequency domain (circular, so loops stay seamless)."""
    X = np.fft.rfft(x)
    f = np.fft.rfftfreq(len(x), 1.0 / SR)
    g = np.ones_like(f)
    if hi is not None:
        g /= 1.0 + (f / hi) ** (2 * order)
    if lo is not None:
        g *= 1.0 - 1.0 / (1.0 + (f / lo) ** (2 * order))
    return np.fft.irfft(X * g, len(x))


def env_ad(n, attack, tau):
    t = np.arange(n) / SR
    return np.minimum(t / max(attack, 1e-4), 1.0) * np.exp(-t / tau)


def chirp(rng, sec, f0, f1, tau, amp=1.0, glide=0.35):
    t = t_axis(sec)
    f = f0 * (f1 / f0) ** np.clip(t / (sec * glide), 0.0, 1.0)
    ph = 2 * np.pi * np.cumsum(f) / SR
    return amp * np.sin(ph) * env_ad(len(t), 0.002, tau)


def add_at(dst, src, at):
    i = int(at * SR)
    n = min(len(src), len(dst) - i)
    if n > 0 and i >= 0:
        dst[i:i + n] += src[:n]


def norm(x, peak=0.85):
    return x / max(np.max(np.abs(x)), 1e-6) * peak


def fade_edges(x, ms=4):
    n = int(SR * ms / 1000)
    x = x.copy()
    x[:n] *= np.linspace(0, 1, n)
    x[-n:] *= np.linspace(1, 0, n)
    return x


def save(out_dir, name, x, ogg=True):
    """Writes <name>.ogg (Vorbis, small) via ffmpeg, or <name>.wav if ffmpeg is missing."""
    os.makedirs(out_dir, exist_ok=True)
    x = np.clip(x, -1, 1)
    wav = os.path.join(out_dir, name + ".wav")
    with wave.open(wav, "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(SR)
        w.writeframes((x * 32767).astype("<i2").tobytes())
    size = os.path.getsize(wav)
    if ogg:
        try:
            subprocess.run(["ffmpeg", "-y", "-loglevel", "error", "-i", wav, "-c:a", "libvorbis", "-q:a", "3",
                            os.path.join(out_dir, name + ".ogg")], check=True)
            os.remove(wav)
            size = os.path.getsize(os.path.join(out_dir, name + ".ogg"))
        except Exception as ex:
            print("ogg encode failed, keeping wav:", ex)
    print(f"{name}  {len(x) / SR:.2f}s  {size // 1024} KB")
