#!/usr/bin/env python3
"""
Procedural 48kHz stereo soundtrack & foley synthesizer for bld launch video.
Matches docs/video-blueprint.md B01-B09 (24.0s, 120 BPM, 12 bars, 2 pocket drops).
Pure Python stdlib, seeded deterministic RNG, mastered to -14.0 LUFS, TP <= -1.2 dBFS.
"""

import json
import math
import os
import random
import re
import struct
import subprocess
import sys
import wave

SR = 48000
RNG = random.Random(0xB1D2026)

NOTE = {
    "D1": 36.71, "A1": 55.00, "D2": 73.42, "F2": 87.31, "A2": 110.00,
    "D3": 146.83, "F3": 174.61, "G3": 196.00, "A3": 220.00,
    "C4": 261.63, "D4": 293.66, "F4": 349.23, "A4": 440.00, "D5": 587.33,
}


def clamp(x, lo=-1.0, hi=1.0):
    return lo if x < lo else (hi if x > hi else x)


def biquad_lp(samples, cutoff_hz, q=0.707):
    w0 = 2.0 * math.pi * max(20.0, min(cutoff_hz, SR * 0.45)) / SR
    alpha = math.sin(w0) / (2.0 * q)
    cw = math.cos(w0)
    a0 = 1.0 + alpha
    b0 = ((1.0 - cw) * 0.5) / a0
    b1 = (1.0 - cw) / a0
    b2 = b0
    a1 = (-2.0 * cw) / a0
    a2 = (1.0 - alpha) / a0
    x1 = x2 = y1 = y2 = 0.0
    out = [0.0] * len(samples)
    for i, x0 in enumerate(samples):
        y0 = b0 * x0 + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2
        out[i] = y0
        x2, x1 = x1, x0
        y2, y1 = y1, y0
    return out


def biquad_hp(samples, cutoff_hz, q=0.707):
    w0 = 2.0 * math.pi * max(20.0, min(cutoff_hz, SR * 0.45)) / SR
    alpha = math.sin(w0) / (2.0 * q)
    cw = math.cos(w0)
    a0 = 1.0 + alpha
    b0 = ((1.0 + cw) * 0.5) / a0
    b1 = (-(1.0 + cw)) / a0
    b2 = b0
    a1 = (-2.0 * cw) / a0
    a2 = (1.0 - alpha) / a0
    x1 = x2 = y1 = y2 = 0.0
    out = [0.0] * len(samples)
    for i, x0 in enumerate(samples):
        y0 = b0 * x0 + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2
        out[i] = y0
        x2, x1 = x1, x0
        y2, y1 = y1, y0
    return out


def biquad_bp(samples, center_hz, q=2.0):
    w0 = 2.0 * math.pi * max(20.0, min(center_hz, SR * 0.45)) / SR
    alpha = math.sin(w0) / (2.0 * q)
    cw = math.cos(w0)
    a0 = 1.0 + alpha
    b0 = alpha / a0
    b2 = -b0
    a1 = (-2.0 * cw) / a0
    a2 = (1.0 - alpha) / a0
    x1 = x2 = y1 = y2 = 0.0
    out = [0.0] * len(samples)
    for i, x0 in enumerate(samples):
        y0 = b0 * x0 + b2 * x2 - a1 * y1 - a2 * y2
        out[i] = y0
        x2, x1 = x1, x0
        y2, y1 = y1, y0
    return out


def noise_buf(dur):
    return [RNG.uniform(-1.0, 1.0) for _ in range(int(SR * dur))]


def sweep_bp_noise(dur, f0, f1, q=2.2):
    n = int(SR * dur)
    x1 = x2 = y1 = y2 = 0.0
    out = [0.0] * n
    for i in range(n):
        u = i / max(n - 1, 1)
        fc = f0 * ((f1 / f0) ** u)
        w0 = 2.0 * math.pi * max(25.0, min(fc, SR * 0.44)) / SR
        alpha = math.sin(w0) / (2.0 * q)
        cw = math.cos(w0)
        a0 = 1.0 + alpha
        b0 = alpha / a0
        b2 = -b0
        a1 = (-2.0 * cw) / a0
        a2 = (1.0 - alpha) / a0
        x0 = RNG.uniform(-1.0, 1.0)
        y0 = b0 * x0 + b2 * x2 - a1 * y1 - a2 * y2
        out[i] = y0
        x2, x1 = x1, x0
        y2, y1 = y1, y0
    return out


def sub_drop(dur=1.0, f0=112.0, f1=34.0, grit=0.26):
    n = int(SR * dur)
    out = [0.0] * n
    ph = 0.0
    punch = sweep_bp_noise(0.055, 2800.0, 260.0, q=1.1)
    for i in range(n):
        t = i / SR
        u = t / dur
        freq = f1 + (f0 - f1) * math.exp(-t * 16.0)
        ph += 2.0 * math.pi * freq / SR
        env = (1.0 - math.exp(-t * 320.0)) * math.exp(-t * 3.7) * (1.0 - u * 0.25)
        body = math.sin(ph) + grit * math.sin(ph * 2.0) * math.exp(-t * 9.0)
        val = math.tanh(body * 1.55) * env
        if i < len(punch):
            val += punch[i] * 0.36 * math.exp(-t * 58.0)
        out[i] = val
    return out


def kick(dur=0.30, f0=132.0, f1=42.0):
    n = int(SR * dur)
    out = [0.0] * n
    ph = 0.0
    for i in range(n):
        t = i / SR
        freq = f1 + (f0 - f1) * math.exp(-t * 32.0)
        ph += 2.0 * math.pi * freq / SR
        env = (1.0 - math.exp(-t * 580.0)) * math.exp(-t * 13.0)
        out[i] = math.tanh(math.sin(ph) * 1.45) * env
    return out


def hat(dur=0.045, bright=1.0):
    raw = biquad_hp(noise_buf(dur), 6200.0 * bright)
    out = [0.0] * len(raw)
    for i, v in enumerate(raw):
        t = i / SR
        out[i] = v * math.exp(-t * 88.0)
    return out


def clap(dur=0.14):
    raw = biquad_bp(noise_buf(dur), 1650.0, q=1.1)
    out = [0.0] * len(raw)
    for i, v in enumerate(raw):
        t = i / SR
        # Triple micro-burst transient for tight stereo slap
        burst = 1.0 if (t < 0.006 or 0.011 < t < 0.017 or 0.022 < t < 0.029) else 0.0
        env = (burst * 0.65 + math.exp(-t * 28.0) * 0.72) * (1.0 - t / dur)
        out[i] = math.tanh(v * 2.1) * env
    return out


def metallic_slam(dur=0.65):
    """Benchmark 3.3x FASTER slam: sub + resonant metallic ring + air burst."""
    n = int(SR * dur)
    air = sweep_bp_noise(0.18, 3400.0, 520.0, q=1.2)
    out = [0.0] * n
    freqs = [220.0, 311.1, 466.2, 698.5]
    phs = [0.0] * len(freqs)
    sub = sub_drop(dur, 128.0, 36.0, grit=0.35)
    for i in range(n):
        t = i / SR
        ring = 0.0
        for j, f in enumerate(freqs):
            phs[j] += 2.0 * math.pi * f / SR
            ring += math.sin(phs[j]) * math.exp(-t * (6.5 + j * 2.2)) * 0.22
        val = sub[i] * 0.85 + ring * 0.55
        if i < len(air):
            val += air[i] * 0.48 * math.exp(-t * 16.0)
        out[i] = math.tanh(val * 1.25)
    return out


def liquid_whoosh(dur=0.52, f0=220.0, f1=2400.0, peak=0.52, q=2.0):
    hi = sweep_bp_noise(dur, f0, f1, q=q)
    lo = sweep_bp_noise(dur, f0 * 0.5, f1 * 0.32, q=1.2)
    n = len(hi)
    out = [0.0] * n
    for i in range(n):
        u = i / max(n - 1, 1)
        env = (u / peak) ** 1.75 if u < peak else ((1.0 - u) / max(1.0 - peak, 0.01)) ** 2.2
        out[i] = (hi[i] * 0.72 + lo[i] * 0.56) * env
    return out


def taut_riser(dur=1.4, f0=110.0, f1=980.0):
    n = int(SR * dur)
    air = sweep_bp_noise(dur, 240.0, 5600.0, q=2.6)
    out = [0.0] * n
    ph1 = ph2 = 0.0
    for i in range(n):
        u = i / max(n - 1, 1)
        env = (u ** 2.3) * (1.0 - max(0.0, (u - 0.96) / 0.04) * 0.4)
        freq = f0 * ((f1 / f0) ** (u ** 1.2))
        ph1 += 2.0 * math.pi * freq / SR
        ph2 += 2.0 * math.pi * (freq * 1.503) / SR
        out[i] = math.tanh((math.sin(ph1) * 0.42 + math.sin(ph2) * 0.25 + air[i] * 0.95) * env * 1.4)
    return out


def ui_click(pitch=1850.0, body=240.0):
    n = int(SR * 0.04)
    hp = biquad_hp(noise_buf(0.04), 1900.0)
    out = [0.0] * n
    ph = 0.0
    for i in range(n):
        t = i / SR
        ph += 2.0 * math.pi * (pitch * math.exp(-t * 115.0) + body) / SR
        out[i] = math.sin(ph) * math.exp(-t * 95.0) * 0.55 + hp[i] * math.exp(-t * 260.0) * 0.90
    return out


def soft_tick(freq=1320.0):
    n = int(SR * 0.022)
    return [math.sin(2.0 * math.pi * freq * (i / SR)) * math.exp(-(i / SR) * 280.0) * 0.55 for i in range(n)]


def glass_chime(notes, dur=2.2):
    n = int(SR * dur)
    out = [0.0] * n
    for idx, f in enumerate(notes):
        ph = ph2 = 0.0
        delay = int(idx * 0.028 * SR)
        for j in range(n - delay):
            t = j / SR
            ph += 2.0 * math.pi * f / SR
            ph2 += 2.0 * math.pi * (f * 2.003) / SR
            env = (1.0 - math.exp(-t * 110.0)) * math.exp(-t * (1.75 + idx * 0.22))
            out[delay + j] += (math.sin(ph) * 0.72 + math.sin(ph2) * 0.22) * env
    scale = 1.0 / max(len(notes) * 0.65, 1.0)
    return [x * scale for x in out]


def wide_crimson_pad(dur, pockets, ducks):
    """Wide stereo detuned D-minor dark crimson drone bed (target correlation ~0.45-0.65)."""
    n = int(SR * dur)
    L = [0.0] * n
    R = [0.0] * n
    # Hard-panned detuned pairs for lush headphone width
    voices = [
        (NOTE["D1"], 0.36, 0.0, 0.0),
        (NOTE["D2"] * 0.995, 0.32, 0.2, -0.82),
        (NOTE["D2"] * 1.005, 0.32, 1.4, 0.82),
        (NOTE["A2"] * 0.994, 0.22, 0.7, -0.92),
        (NOTE["A2"] * 1.006, 0.22, 2.3, 0.92),
        (NOTE["F3"] * 0.996, 0.14, 0.5, -0.76),
        (NOTE["A3"] * 1.004, 0.14, 1.9, 0.76),
        (NOTE["D4"], 0.07, 2.8, 0.45),
        (NOTE["C4"], 0.05, 1.1, -0.45),
    ]
    for freq, amp, ph0, pan in voices:
        lg = math.cos((pan + 1.0) * math.pi * 0.25)
        rg = math.sin((pan + 1.0) * math.pi * 0.25)
        ph = ph0
        rate = RNG.uniform(0.09, 0.24)
        for i in range(n):
            t = i / SR
            ph += 2.0 * math.pi * (freq * (1.0 + 0.0022 * math.sin(2.0 * math.pi * rate * t + ph0))) / SR
            # Soft triangle-saw warmth
            s = math.sin(ph) * 0.68 + math.sin(ph * 2.0) * 0.20 + math.sin(ph * 3.0) * 0.08 + math.sin(ph * 4.0) * 0.04
            breath = 0.82 + 0.18 * math.sin(2.0 * math.pi * (rate * 0.8) * t + ph0 * 1.2)
            v = s * amp * breath
            L[i] += v * lg
            R[i] += v * rg

    # Split dynamic warmth: darker in intro/outro, richer in climax
    L_lo = biquad_lp(L, 380.0, q=0.7)
    R_lo = biquad_lp(R, 360.0, q=0.7)
    L_hi = biquad_lp(L, 1280.0, q=0.68)
    R_hi = biquad_lp(R, 1240.0, q=0.68)

    oL = [0.0] * n
    oR = [0.0] * n
    for i in range(n):
        t = i / SR
        # Filter opens up after 4.0s drop and peaks around 16.5-19.5s 3D stack
        if t < 4.0:
            open_u = 0.15 + 0.65 * (t / 4.0)
        elif t < 19.5:
            open_u = 0.78 + 0.22 * math.sin((t - 4.0) / 15.5 * math.pi)
        else:
            open_u = max(0.18, 0.75 * (1.0 - (t - 20.0) / 4.0))
        l = L_lo[i] * (1.0 - open_u) + L_hi[i] * open_u
        r = R_lo[i] * (1.0 - open_u) + R_hi[i] * open_u

        # Smooth tail fade-out at end
        env = min(1.0, t / 0.06) * min(1.0, max(0.0, (dur - t) / 0.65))
        # Subtle sidechain pulse on quarter beats once beat drops
        if 4.0 <= t < 19.5:
            bu = (t * 2.0) % 1.0
            env *= 0.80 + 0.20 * (1.0 - math.exp(-bu * 7.0))
        # Hard duck during signature Pocket Drops!
        for p0, p1 in pockets:
            if p0 - 0.03 <= t <= p1 + 0.01:
                if t < p0 + 0.02:
                    env *= max(0.02, 1.0 - (t - (p0 - 0.03)) / 0.05)
                else:
                    env *= 0.02
        for d0, d1, depth in ducks:
            if d0 <= t <= d1:
                env *= 1.0 - depth * math.exp(-((t - d0) / 0.22))
        oL[i] = l * env
        oR[i] = r * env
    return oL, oR


def in_pocket(t, pockets):
    return any(p0 - 0.01 <= t < p1 - 0.01 for p0, p1 in pockets)


def add_stereo_reverb(L, R, delay_ms=41.0, decay=0.25):
    n = len(L)
    d1 = int(SR * delay_ms / 1000.0)
    d2 = int(SR * (delay_ms * 1.53) / 1000.0)
    oL = list(L)
    oR = list(R)
    for i in range(n):
        if i >= d1:
            oL[i] += R[i - d1] * decay
            oR[i] += L[i - d1] * decay
        if i >= d2:
            oL[i] += oL[i - d2] * (decay * 0.42)
            oR[i] += oR[i - d2] * (decay * 0.42)
    return oL, oR


class Mix:
    def __init__(self, dur):
        self.dur = dur
        self.n = int(SR * dur)
        self.L = [0.0] * self.n
        self.R = [0.0] * self.n

    def put(self, t, mono, gain=1.0, pan=0.0):
        s0 = int(t * SR)
        lg = math.cos((clamp(pan) + 1.0) * math.pi * 0.25) * gain
        rg = math.sin((clamp(pan) + 1.0) * math.pi * 0.25) * gain
        for i, v in enumerate(mono):
            idx = s0 + i
            if 0 <= idx < self.n:
                self.L[idx] += v * lg
                self.R[idx] += v * rg

    def put_stereo(self, t, left, right, gain=1.0):
        s0 = int(t * SR)
        for i in range(min(len(left), len(right))):
            idx = s0 + i
            if 0 <= idx < self.n:
                self.L[idx] += left[i] * gain
                self.R[idx] += right[i] * gain

    def typing(self, t0, t1, chars, gain=0.14):
        step = (t1 - t0) / max(chars, 1)
        for i in range(chars):
            self.put(t0 + i * step + RNG.uniform(-0.004, 0.004), ui_click(2100.0 + RNG.uniform(-220, 220), 290.0), gain * RNG.uniform(0.7, 1.15), RNG.uniform(-0.2, 0.2))

    def write_raw(self, path):
        with wave.open(path, "wb") as wf:
            wf.setnchannels(2)
            wf.setsampwidth(2)
            wf.setframerate(SR)
            buf = bytearray(self.n * 4)
            for i in range(self.n):
                struct.pack_into("<hh", buf, i * 4, int(clamp(self.L[i]) * 32767), int(clamp(self.R[i]) * 32767))
            wf.writeframes(buf)


def build_score(tl):
    dur = float(tl["duration"])
    pockets = [tuple(p) for p in tl.get("pocketDrops", [])]
    s = tl["scenes"]
    mix = Mix(dur)

    ducks = [(0.0, 0.8, 0.45), (4.0, 4.9, 0.55), (7.7, 8.5, 0.50), (12.0, 12.8, 0.55), (16.5, 17.4, 0.52), (20.0, 21.0, 0.55)]
    padL, padR = wide_crimson_pad(dur, pockets, ducks)
    mix.put_stereo(0.0, padL, padR, gain=0.52)

    # Half-time heartbeat intro (Bars 1-2: 0.0, 1.0, 2.0, 3.0)
    mix.put(0.00, sub_drop(1.15, 122.0, 32.0, grit=0.26), 0.78)
    mix.put(1.00, kick(0.35, 108.0, 38.0), 0.52)
    mix.put(2.00, kick(0.34, 124.0, 40.0), 0.58)
    mix.put(2.00, liquid_whoosh(0.45, 220.0, 1900.0, peak=0.45, q=2.0), 0.30, pan=-0.25)
    mix.put(3.00, kick(0.32, 118.0, 40.0), 0.52)

    # Rising fluid sweep & taut riser straight into 4.00s FULL DROP!
    mix.put(2.35, liquid_whoosh(1.55, 190.0, 2400.0, peak=0.78, q=1.9), 0.36, pan=0.0)
    mix.put(2.50, taut_riser(1.50, 95.0, 980.0), 0.42)

    # 4.00s FULL DROP + driving 120 BPM groove (Bars 3-10, cutting clean on Pocket Drops!)
    t = 4.00
    beat = 0
    while t < 19.50:
        if not in_pocket(t, pockets):
            # 4-on-the-floor kick
            mix.put(t, kick(0.30, 134.0, 42.0), 0.48 if beat % 2 == 0 else 0.40)
            # Crisp stereo clap on beats 2 & 4
            if beat % 2 == 1:
                mix.put(t, clap(), 0.20, pan=0.14 if beat % 4 == 1 else -0.14)
        # 8th-note hi-hat groove
        for sub_i in (0, 1):
            th = t + sub_i * 0.25
            if th < 19.50 and not in_pocket(th, pockets):
                pan_h = -0.38 if sub_i == 0 else 0.38
                mix.put(th, hat(0.042, 1.0 if sub_i == 0 else 1.25), 0.13 if sub_i == 1 else 0.08, pan=pan_h)
        t += 0.50
        beat += 1

    # B03: 4.00s Celebration smash
    mix.put(4.00, sub_drop(1.10, 132.0, 31.0, grit=0.28), 0.82)
    mix.put(4.02, glass_chime([NOTE["D3"], NOTE["A3"], NOTE["D4"], NOTE["F4"]], 2.2), 0.28)
    mix.put(s["b03_celebrate"]["chips"], ui_click(1920.0, 260.0), 0.20, pan=-0.2)

    # B04: Benchmark race ticks + 7.70s 3.3x FASTER metallic slam!
    bm = s["b04_bench"]
    mix.put(bm["in"] - 0.1, liquid_whoosh(0.42, 340.0, 2400.0, peak=0.5, q=2.2), 0.30, pan=0.28)
    tt = bm["raceStart"]
    idx = 0
    while tt < bm["winner"] - 0.06:
        mix.put(tt, soft_tick(1120.0 + (idx % 4) * 150.0), 0.11, pan=-0.3 + 0.6 * ((tt - bm["raceStart"]) / 1.5))
        tt += 0.125
        idx += 1
    mix.put(bm["winner"], metallic_slam(0.75), 0.80)
    mix.put(bm["winner"] + 0.02, glass_chime([NOTE["D3"], NOTE["F3"], NOTE["A3"], NOTE["D4"], NOTE["A4"]], 2.0), 0.26)

    # B05: Blood-tank treemap + cursor wake swish + click -> Pocket Drop #1 (11.50-12.00s)
    tm = s["b05_treemap"]
    mix.put(tm["hit"], sub_drop(0.65, 118.0, 38.0, grit=0.18), 0.48)
    mix.put(tm["in"] + 0.3, liquid_whoosh(0.85, 280.0, 1650.0, peak=0.45, q=2.5), 0.28, pan=-0.25)
    mix.put(tm["click"], ui_click(2240.0, 310.0), 0.38, pan=0.22)
    mix.put(tm["click"] + 0.02, glass_chime([NOTE["F3"], NOTE["A3"]], 0.55), 0.14, pan=0.22)

    # B06: 12.00s POST-POCKET SLAM into Security List + Zip Slip block
    sec = s["b06_security"]
    mix.put(sec["in"], sub_drop(1.05, 136.0, 32.0, grit=0.30), 0.84)
    mix.put(sec["in"] + 0.02, clap(), 0.34)
    mix.put(sec["slipHit"], ui_click(2400.0, 360.0), 0.26, pan=0.18)
    mix.put(sec["slipHit"] + 0.09, ui_click(2100.0, 320.0), 0.22, pan=0.18)

    # B07: Console Logs + staggered binary size counters
    lg = s["b07_logs"]
    mix.put(lg["in"] - 0.08, liquid_whoosh(0.38, 1900.0, 360.0, peak=0.35, q=2.0), 0.26)
    for i, bt in enumerate(lg["beats"]):
        mix.put(bt, ui_click(1680.0 + i * 210.0, 230.0), 0.24, pan=-0.35 + i * 0.24)
        mix.put(bt, soft_tick(960.0 + i * 160.0), 0.16, pan=-0.35 + i * 0.24)

    # B08: 16.50s 3D Isometric Glass Stack unfold + 18.00s peak slam -> Pocket Drop #2 (19.50-20.00s)
    st = s["b08_stack"]
    mix.put(st["in"] - 0.45, taut_riser(0.45, 220.0, 1280.0), 0.26)
    mix.put(st["in"], sub_drop(1.05, 128.0, 33.0, grit=0.25), 0.72)
    mix.put(st["in"], liquid_whoosh(0.75, 220.0, 2800.0, peak=0.52, q=2.0), 0.36)
    mix.put(st["slam"], sub_drop(1.20, 142.0, 30.0, grit=0.34), 0.90)
    mix.put(st["slam"] + 0.02, glass_chime([NOTE["D3"], NOTE["A3"], NOTE["D4"], NOTE["F4"], NOTE["A4"]], 1.4), 0.26)

    # Hard cut silence pocket cleanup (guarantee crisp Leech-style silence inside pockets!)
    for p0, p1 in pockets:
        i0 = int(p0 * SR)
        i1 = int(p1 * SR)
        fade = int(0.025 * SR)
        for i in range(max(0, i0), min(mix.n, i1)):
            if i < i0 + fade:
                g = max(0.03, 1.0 - (i - i0) / max(fade, 1))
            elif i > i1 - fade:
                g = max(0.03, (i - (i1 - fade)) / max(fade, 1))
            else:
                g = 0.03
            mix.L[i] *= g
            mix.R[i] *= g

    # B09: 20.00s FINAL SLAM -> Closing Bookend CTA (resolve + warm heartbeat fade)
    cta = s["b09_cta"]
    mix.put(cta["in"], sub_drop(1.45, 134.0, 30.0, grit=0.28), 0.92)
    mix.put(cta["in"] + 0.02, glass_chime([NOTE["D2"], NOTE["A2"], NOTE["D3"], NOTE["F3"], NOTE["A3"], NOTE["D4"]], 3.6), 0.34)
    mix.typing(cta["typeStart"], cta["typeEnd"], len("brew install suwupnil/tap/bld"), gain=0.14)
    mix.put(cta["urlIn"], glass_chime([NOTE["A3"], NOTE["D4"], NOTE["A4"], NOTE["D5"]], 2.4), 0.20)
    mix.put(22.00, kick(0.45, 92.0, 35.0), 0.44)

    return mix


def measure_audio(wav_path):
    p = subprocess.run(["ffmpeg", "-i", wav_path, "-af", "ebur128=peak=true", "-f", "null", "-"], capture_output=True, text=True)
    m_i = re.findall(r"I:\s+(-?\d+\.\d+)\s+LUFS", p.stderr)
    m_tp = re.findall(r"Peak:\s+(-?\d+\.\d+)\s+dBFS", p.stderr)
    return (float(m_i[-1]) if m_i else -99.0), (float(m_tp[-1]) if m_tp else 0.0)


def main():
    tl_path = sys.argv[1] if len(sys.argv) > 1 else "/Users/swap/Developer/bld/video/timeline.json"
    out_wav = sys.argv[2] if len(sys.argv) > 2 else "/Users/swap/.gemini/antigravity-cli/brain/3a3a7c8c-6c44-4867-bcf7-6c213b65c8cc/scratch/bld-audio.wav"
    tmp_wav = "/tmp/bld_audio_raw.wav"
    os.makedirs(os.path.dirname(out_wav), exist_ok=True)
    with open(tl_path) as f:
        tl = json.load(f)
    mix = build_score(tl)
    L, R = add_stereo_reverb(mix.L, mix.R, delay_ms=41.0, decay=0.22)
    peak = max(max(abs(x) for x in L), max(abs(x) for x in R), 1e-6)
    norm = 0.85 / peak
    mix.L = [x * norm for x in L]
    mix.R = [x * norm for x in R]
    mix.write_raw(tmp_wav)

    # Check stereo correlation
    num = sum(a * b for a, b in zip(mix.L[::48], mix.R[::48]))
    den = math.sqrt(max(1e-12, sum(a * a for a in mix.L[::48]) * sum(b * b for b in mix.R[::48])))
    corr = num / den

    # Two-pass loudnorm -> exact -14.0 LUFS, TP -1.5 dBFS (headroom for AAC)
    p1 = subprocess.run(["ffmpeg", "-y", "-i", tmp_wav, "-af", "loudnorm=I=-14.0:TP=-1.5:LRA=8:print_format=json", "-f", "null", "-"], capture_output=True, text=True)
    jm = re.search(r"\{[^{}]*\"input_i\"[^{}]*\}", p1.stderr, re.S)
    if jm:
        st = json.loads(jm.group(0))
        af = (
            f"loudnorm=I=-14.0:TP=-1.5:LRA=8:"
            f"measured_I={st['input_i']}:measured_TP={st['input_tp']}:"
            f"measured_LRA={st['input_lra']}:measured_thresh={st['input_thresh']}:"
            f"offset={st['target_offset']}:linear=true"
        )
    else:
        af = "loudnorm=I=-14.0:TP=-1.5:LRA=8"
    subprocess.run(["ffmpeg", "-y", "-loglevel", "error", "-i", tmp_wav, "-af", af, "-ar", str(SR), "-ac", "2", "-c:a", "pcm_s16le", out_wav], check=True)
    lufs, tp = measure_audio(out_wav)
    print(f"[audio] Mastered {out_wav} | {tl['duration']:.2f}s | {SR}Hz stereo | corr={corr:.3f} | I={lufs:.2f} LUFS | TP={tp:.2f} dBFS")


if __name__ == "__main__":
    main()
