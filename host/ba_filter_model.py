"""Bit-exact Python golden model of rtl/ba_filter.v.

Used to (1) generate expected outputs for the Verilog testbenches, (2) check what the FPGA
sends back over UART, and (3) explore parameters (dt, timestamp width) before touching RTL.
If the hardware and this model ever disagree, one of them has a bug.
"""
from __future__ import annotations

from typing import Iterable, List, Tuple

from dvs_events import HEIGHT, WIDTH, Event

NEIGHBOURS = [(-1, -1), (0, -1), (1, -1), (-1, 0), (1, 0), (-1, 1), (0, 1), (1, 1)]  # same order as RTL


class BAFilter:

    def __init__(self, dt_us: int = 5000, ts_bits: int = 16, width: int = WIDTH, height: int = HEIGHT):
        self.dt = dt_us
        self.mask = (1 << ts_bits) - 1
        self.w, self.h = width, height
        self.valid = [[False] * width for _ in range(height)]
        self.ts = [[0] * width for _ in range(height)]

    def process(self, ev: Event) -> bool:
        """Returns True if the event passes. Updates the neighbour map exactly like the RTL."""
        t = ev.t & self.mask
        age = (t - self.ts[ev.y][ev.x]) & self.mask        # modulo 2^TW, as in hardware
        passed = self.valid[ev.y][ev.x] and age < self.dt
        for dx, dy in NEIGHBOURS:
            nx, ny = ev.x + dx, ev.y + dy
            if 0 <= nx < self.w and 0 <= ny < self.h:
                self.valid[ny][nx] = True
                self.ts[ny][nx] = t
        return passed

    def run(self, events: Iterable[Event]) -> Tuple[List[Event], List[bool]]:
        events = list(events)
        decisions = [self.process(e) for e in events]
        return decisions_to_events(events, decisions), decisions


def decisions_to_events(events, decisions):
    return [e for e, d in zip(events, decisions) if d]


def score(events: List[Event], decisions: List[bool]) -> dict:
    """Precision/recall on synthetic data, where each event carries a ground-truth label."""
    tp = sum(1 for e, d in zip(events, decisions) if d and e.signal)
    fp = sum(1 for e, d in zip(events, decisions) if d and not e.signal)
    fn = sum(1 for e, d in zip(events, decisions) if not d and e.signal)
    tn = sum(1 for e, d in zip(events, decisions) if not d and not e.signal)
    return {
        'signal_kept_pct': 100.0 * tp / max(1, tp + fn),
        'noise_removed_pct': 100.0 * tn / max(1, tn + fp),
        'passed': tp + fp, 'total': len(events),
    }
