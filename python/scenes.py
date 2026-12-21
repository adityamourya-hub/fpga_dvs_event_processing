"""Synthetic DVS motion scenes, the noise filter, and the event-to-spike binning.

Six classes: a bar translating right / left / down / up, or rotating cw / ccw.
Contrast is randomised per segment (bright or dark bar), so polarity alone does not
reveal the direction: the network has to use the order in which cells fire.
"""
from __future__ import annotations

import ctypes
import os
import shutil
import subprocess
import sys
import tempfile
from typing import List, Tuple

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, '..', 'host'))
from ba_filter_model import BAFilter          # noqa: E402
from dvs_events import Event                  # noqa: E402

CLASSES = ['right', 'left', 'down', 'up', 'cw', 'ccw']
BIN_SHIFT = 13                 # one SNN time step = 2^13 us = 8.192 ms, i.e. ts[15:13]
GRID = 8                       # 128x128 pixels -> 8x8 cells of 16x16 pixels
N_IN = GRID * GRID * 2         # x 2 polarities


def segment(cls: int, t0: int, dur: int, rng: np.random.Generator, density: float = 0.25):
    """Events (x, y, p, t) of one motion segment. density = events per pixel swept per edge."""
    dt = 500
    t = np.arange(0, dur, dt)
    length, width = rng.uniform(60, 110), rng.uniform(3, 8)
    cx, cy = 64 + rng.uniform(-10, 10), 64 + rng.uniform(-10, 10)
    flip = rng.integers(2)
    out = []
    for lead in (1, -1):
        if cls < 4:
            speed = rng.uniform(150, 400)
            ang = [0, np.pi, np.pi / 2, -np.pi / 2][cls] + rng.uniform(-0.15, 0.15)
            n = np.array([np.cos(ang), np.sin(ang)])
            span = 128 + width
            if lead == 1:
                phase, spd = rng.uniform(0, span), speed
            n_ev = rng.poisson(length * spd * dt * 1e-6 * density, t.size)
            tt = np.repeat(t, n_ev) + rng.integers(0, dt, n_ev.sum())
            d = (phase + spd * tt * 1e-6) % span - span / 2 + lead * width / 2
            s = rng.uniform(-length / 2, length / 2, tt.size)
            x = 64 + d * n[0] - s * n[1]
            y = 64 + d * n[1] + s * n[0]
        else:
            if lead == 1:
                om = 2 * np.pi * rng.uniform(0.6, 1.4) * (1 if cls == 4 else -1)
                a0 = rng.uniform(0, 2 * np.pi)
            R = length / 2                                      # sweeps two sectors
            n_ev = rng.poisson(R * R * abs(om) * dt * 1e-6 * density, t.size)
            tt = np.repeat(t, n_ev) + rng.integers(0, dt, n_ev.sum())
            r = R * np.sqrt(rng.uniform(0, 1, tt.size)) * rng.choice([-1, 1], tt.size)
            a = a0 + om * tt * 1e-6
            off = lead * np.sign(om) * np.sign(r) * width / 2   # leading edge of each arm
            x = cx + r * np.cos(a) - off * np.sin(a)
            y = cy + r * np.sin(a) + off * np.cos(a)
        x = np.floor(x + rng.normal(0, 0.4, x.size)).astype(int)
        y = np.floor(y + rng.normal(0, 0.4, y.size)).astype(int)
        pol = np.full(x.size, (1 if lead == 1 else 0) ^ flip)
        ok = (x >= 0) & (x < 128) & (y >= 0) & (y < 128)
        out.append(np.stack([x[ok], y[ok], pol[ok], tt[ok] + t0]))
    return np.concatenate(out, axis=1)


def stream(classes: List[int], seg_us: int, noise_hz: float, rng, density: float = 0.25) -> np.ndarray:
    """Back-to-back segments plus uniform background noise. Returns int64 [4, N] sorted by time."""
    parts = [segment(c, i * seg_us, seg_us, rng, density) for i, c in enumerate(classes)]
    total = seg_us * len(classes)
    n = rng.poisson(noise_hz * 128 * 128 * total * 1e-6)
    parts.append(np.stack([rng.integers(0, 128, n), rng.integers(0, 128, n),
                           rng.integers(0, 2, n), rng.integers(0, total, n)]))
    ev = np.concatenate(parts, axis=1).astype(np.int64)
    return ev[:, np.argsort(ev[3], kind='stable')]


_lib = None


def _load_c():
    global _lib
    if _lib is None:
        cc = shutil.which('gcc') or shutil.which('cc')
        if not cc:
            _lib = False
        else:
            so = os.path.join(tempfile.mkdtemp(), 'ba_fast.so')
            subprocess.check_call([cc, '-O3', '-shared', '-fPIC', '-o', so, os.path.join(HERE, 'ba_fast.c')])
            _lib = ctypes.CDLL(so)
    return _lib


def filter_events(ev: np.ndarray, dt_us: int = 5000, force_python: bool = False) -> np.ndarray:
    """Boolean pass mask from the background-activity filter (C if available, else the golden model)."""
    lib = None if force_python else _load_c()
    if not lib:
        m = BAFilter(dt_us=dt_us)
        return np.array([m.process(Event(*map(int, e))) for e in ev.T], bool)
    x, y = ev[0].astype(np.uint8), ev[1].astype(np.uint8)
    t = np.ascontiguousarray(ev[3], np.int64)
    out = np.zeros(ev.shape[1], np.uint8)
    p = lambda a: a.ctypes.data_as(ctypes.c_void_p)      # noqa: E731
    lib.ba_filter(ev.shape[1], p(x), p(y), p(t), dt_us, p(out))
    return out.astype(bool)


def bin_spikes(ev: np.ndarray, steps: int, thr: int, t0_bin: int = 0) -> np.ndarray:
    """Per time step: input i = {y[6:4], x[6:4], p} spikes if its cell collected >= thr events."""
    b = (ev[3] >> BIN_SHIFT) - t0_bin
    idx = ((ev[1] >> 4) << 4) | ((ev[0] >> 4) << 1) | ev[2]
    ok = (b >= 0) & (b < steps)
    cnt = np.zeros((steps, N_IN), np.int32)
    np.add.at(cnt, (b[ok], idx[ok]), 1)
    return (cnt >= thr).astype(np.uint8)
