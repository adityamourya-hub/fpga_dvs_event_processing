"""Bit-exact integer model of rtl/snn/snn_core.v.

Two dense layers of current-based (CUBA) leaky integrate-and-fire neurons, all state in
16-bit saturating two's complement, all leaks are arithmetic right shifts:

    U += sum of weights of the inputs that spiked
    V  = V - (V >> kv) + U
    hidden layer: if V >= vth: spike, V = 0       output layer: never spikes, V is the class score
    U  = U - (U >> ku)
"""
from __future__ import annotations

from dataclasses import dataclass

import numpy as np

LO, HI = -32768, 32767


def sat(x):
    return np.clip(x, LO, HI)


@dataclass
class Params:
    w1: np.ndarray            # [N_IN, H] int8
    w2: np.ndarray            # [H, C]   int8
    vth: int
    ku1: int
    kv1: int
    ku2: int
    kv2: int
    bin_thr: int
    dt_us: int


class SNN:
    def __init__(self, p: Params):
        self.p = p
        h, c = p.w2.shape
        self.u1, self.v1 = np.zeros(h, np.int64), np.zeros(h, np.int64)
        self.u2, self.v2 = np.zeros(c, np.int64), np.zeros(c, np.int64)

    @staticmethod
    def _integrate(u, w, spikes):
        for i in np.flatnonzero(spikes):       # saturate after every synapse, like the hardware
            u = sat(u + w[i])
        return u

    def step(self, x):
        p = self.p
        self.u1 = self._integrate(self.u1, p.w1.astype(np.int64), x)
        self.v1 = sat(self.v1 - (self.v1 >> p.kv1) + self.u1)
        s = self.v1 >= p.vth
        self.v1[s] = 0
        self.u1 = self.u1 - (self.u1 >> p.ku1)
        self.u2 = self._integrate(self.u2, p.w2.astype(np.int64), s)
        self.v2 = sat(self.v2 - (self.v2 >> p.kv2) + self.u2)
        self.u2 = self.u2 - (self.u2 >> p.ku2)
        return s, self.v2.copy()

    def run(self, xs):
        out = [self.step(x) for x in xs]
        return np.array([o[0] for o in out]), np.array([o[1] for o in out])
