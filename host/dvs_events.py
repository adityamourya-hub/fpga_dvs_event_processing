"""DVS event utilities shared by every host tool: packet codec, file I/O, synthetic scenes.

Event = (x, y, p, t_us). x, y in 0..127 (DVS128), p in {0, 1}, t in microseconds.

Wire format (FPGA <-> PC, both directions), 5 bytes:
    0xAA, (p << 7) | x, y (MSB 0), (t >> 8) & 0xFF, t & 0xFF        (t modulo 65536)
"""
from __future__ import annotations

import math
import random
from dataclasses import dataclass
from typing import Iterable, Iterator, List, NamedTuple, Optional

import numpy as np

HEADER = 0xAA
PACKET_LEN = 5
WIDTH = HEIGHT = 128


class Event(NamedTuple):
    x: int
    y: int
    p: int
    t: int          # microseconds (full resolution; packets carry t mod 2^16)
    signal: bool = True   # ground-truth label for synthetic data (not sent to the FPGA)


def encode(ev: Event) -> bytes:
    t = ev.t & 0xFFFF
    return bytes((HEADER, ((ev.p & 1) << 7) | (ev.x & 0x7F), ev.y & 0x7F, t >> 8, t & 0xFF))


def encode_all(events: Iterable[Event]) -> bytes:
    return b''.join(encode(e) for e in events)


def decode_stream(data: bytes) -> Iterator[Event]:
    """Mirror of uart_event_parser.v, including resync on framing errors."""
    i, n = 0, len(data)
    while i + PACKET_LEN <= n:
        if data[i] != HEADER:
            i += 1
            continue
        b1, b2, b3, b4 = data[i + 1:i + 5]
        if b2 & 0x80:            # framing error: resync from this byte
            i += 2
            continue
        yield Event(b1 & 0x7F, b2 & 0x7F, b1 >> 7, (b3 << 8) | b4)
        i += PACKET_LEN


def save_csv(path: str, events: List[Event]) -> None:
    with open(path, 'w') as f:
        f.write('x,y,p,t_us,signal\n')
        for e in events:
            f.write(f'{e.x},{e.y},{e.p},{e.t},{int(e.signal)}\n')


def load_csv(path: str) -> List[Event]:
    out = []
    with open(path) as f:
        next(f)
        for line in f:
            x, y, p, t, s = (int(v) for v in line.strip().split(','))
            out.append(Event(x, y, p, t, bool(s)))
    return out


# ------------------------------------------------------------------ synthetic scenes

@dataclass
class SceneConfig:
    duration_us: int = 500_000
    noise_rate_hz_per_px: float = 0.2      # background activity; real DVS128 ~0.1-1 Hz/px
    bar_speed_px_s: float = 120.0          # moving edge
    bar_width_px: float = 3.0
    events_per_edge_px_per_ms: float = 0.4 # how often each pixel on the edge fires
    start_x_px: float = -10.0              # where the bar starts (negative = off-screen)
    seed: int = 1


def synthetic_scene(cfg: Optional[SceneConfig] = None) -> List[Event]:
    """A vertical bar sweeping left->right plus uniform background-activity noise.

    Signal events are spatially and temporally correlated (an edge); noise events are
    Poisson per pixel and isolated. That is exactly the structure the BA filter exploits.
    """
    cfg = cfg or SceneConfig()
    rng = random.Random(cfg.seed)
    events: List[Event] = []

    # signal: leading edge = ON events, trailing edge = OFF events
    step_us = 1000
    for t0 in range(0, cfg.duration_us, step_us):
        xc = (cfg.start_x_px + 10 + cfg.bar_speed_px_s * t0 / 1e6) % (WIDTH + 20) - 10
        for edge_x, pol in ((xc + cfg.bar_width_px / 2, 1), (xc - cfg.bar_width_px / 2, 0)):
            xi = int(round(edge_x))
            if not 0 <= xi < WIDTH:
                continue
            for y in range(16, 112):
                if rng.random() < cfg.events_per_edge_px_per_ms:
                    events.append(Event(xi, y, pol, t0 + rng.randrange(step_us), True))

    # noise: Poisson process over the whole array
    total_rate = cfg.noise_rate_hz_per_px * WIDTH * HEIGHT      # events per second
    t = 0.0
    while True:
        t += rng.expovariate(total_rate) * 1e6
        if t >= cfg.duration_us:
            break
        events.append(Event(rng.randrange(WIDTH), rng.randrange(HEIGHT), rng.randrange(2), int(t), False))

    events.sort(key=lambda e: e.t)
    return events


def event_frame(events: Iterable[Event], t_start: int, t_end: int) -> np.ndarray:
    """Accumulate events in [t_start, t_end) into a signed image (+1 ON, -1 OFF)."""
    img = np.zeros((HEIGHT, WIDTH), dtype=np.int16)
    for e in events:
        if t_start <= e.t < t_end:
            img[e.y, e.x] += 1 if e.p else -1
    return img
