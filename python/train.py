"""Train the motion classifier (surrogate-gradient BPTT, plain numpy) and save int8 weights.

    python3 python/train.py --out apps/motion/model.npz        # a few minutes on a laptop CPU

Weights are quantised to int8 in the forward pass during training (straight-through estimator).
"""
import argparse
import json
import os
import time

import numpy as np

from scenes import CLASSES, N_IN, bin_spikes, filter_events, stream
from snn_model import SNN, Params

STEPS, SEG_US, BURN = 122, 500_000, 25       # two 0.5 s segments; score after 25 steps (~0.2 s)
WS, VTH = 64, 64                             # weight scale: float 1.0 = 64
KU1, KV1, KU2, KV2 = 2, 3, 2, 3
BIN_THR, DT_US = 2, 5000


def dataset(n, seed, noise=(0.05, 0.5), use_filter=True):
    rng = np.random.default_rng(seed)
    X, Y = np.zeros((n, STEPS, N_IN), np.uint8), np.zeros((n, STEPS), np.int64)
    for k in range(n):
        cls = list(rng.integers(0, len(CLASSES), 2))
        ev = stream(cls, SEG_US, rng.uniform(*noise), rng, rng.uniform(0.15, 0.35))
        if use_filter:
            ev = ev[:, filter_events(ev, DT_US)]
        X[k] = bin_spikes(ev, STEPS, BIN_THR)
        mid = (np.arange(STEPS) * 8192 + 4096) // SEG_US
        Y[k] = np.array(cls)[np.minimum(mid, 1)]
    return X, Y


def score_mask():
    t = np.arange(STEPS)
    return ((t * 8192) % SEG_US) >= BURN * 8192


def quant(w):
    return np.clip(np.round(w * WS), -127, 127) / WS


def forward(x, W1, W2):
    """x [B,T,N]. Returns traces needed for BPTT."""
    B, T, _ = x.shape
    a1, b1, a2, b2 = 1 - 2.**-KU1, 1 - 2.**-KV1, 1 - 2.**-KU2, 1 - 2.**-KV2
    I1 = x @ W1
    H, C = W2.shape
    u1 = v1 = np.zeros((B, H), np.float32)
    u2 = v2 = np.zeros((B, C), np.float32)
    s = np.zeros((B, T, H), np.float32); V1 = np.zeros_like(s); V2 = np.zeros((B, T, C), np.float32)
    for t in range(T):
        u1 = a1 * u1 + I1[:, t]
        v1 = b1 * v1 + u1
        V1[:, t] = v1
        s[:, t] = v1 >= VTH / WS
        v1 = v1 * (1 - s[:, t])
        u2 = a2 * u2 + s[:, t] @ W2
        v2 = b2 * v2 + u2
        V2[:, t] = v2
    return s, V1, V2


def backward(x, s, V1, W2, dV2):
    B, T, _ = x.shape
    a1, b1, a2, b2 = 1 - 2.**-KU1, 1 - 2.**-KV1, 1 - 2.**-KU2, 1 - 2.**-KV2
    gv2 = gu2 = 0.
    gv1 = gu1 = np.zeros_like(s[:, 0])
    G2, G1 = np.zeros((B, T, W2.shape[1]), np.float32), np.zeros_like(s)
    surr = 0.5 / (1 + 2 * np.abs(V1 - VTH / WS)) ** 2
    for t in range(T - 1, -1, -1):
        gv2 = dV2[:, t] + b2 * gv2
        gu2 = gv2 + a2 * gu2
        G2[:, t] = gu2
        gv1 = (gu2 @ W2.T) * surr[:, t] + b1 * (1 - s[:, t]) * gv1
        gu1 = gv1 + a1 * gu1
        G1[:, t] = gu1
    f = lambda a, g: a.reshape(-1, a.shape[-1]).T @ g.reshape(-1, g.shape[-1])   # noqa: E731
    return f(x, G1), f(s, G2)


def int_params(W1, W2):
    q = lambda w: np.clip(np.round(w * WS), -127, 127).astype(np.int8)           # noqa: E731
    return Params(q(W1), q(W2), VTH, KU1, KV1, KU2, KV2, BIN_THR, DT_US)


def evaluate(p, X, Y):
    """Per-time-step accuracy of the bit-exact integer model (after the burn-in)."""
    m, conf, spk = score_mask(), np.zeros((len(CLASSES),) * 2, int), 0
    for x, y in zip(X, Y):
        s, v = SNN(p).run(x)
        np.add.at(conf, (y[m], v.argmax(1)[m]), 1)
        spk += s.sum()
    return np.trace(conf) / conf.sum(), conf, spk / (len(X) * STEPS)


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('--out', default='apps/motion/model.npz')
    ap.add_argument('--hidden', type=int, default=32)
    ap.add_argument('--train', type=int, default=3000)
    ap.add_argument('--test', type=int, default=300)
    ap.add_argument('--epochs', type=int, default=30)
    ap.add_argument('--seed', type=int, default=0)
    ap.add_argument('--no-filter', action='store_true', help='train on unfiltered events (for noise_sweep.py)')
    a = ap.parse_args()
    t0 = time.time()
    X, Y = dataset(a.train, 1000 + a.seed, use_filter=not a.no_filter)
    Xt, Yt = dataset(a.test, 999_000 + a.seed, use_filter=not a.no_filter)
    print(f'data {X.shape} in {time.time() - t0:.0f}s, input spike rate {X.mean() * N_IN:.1f}/step')
    rng = np.random.default_rng(a.seed)
    P = [rng.normal(0, 0.15, (N_IN, a.hidden)).astype(np.float32),
         rng.normal(0, 0.15, (a.hidden, len(CLASSES))).astype(np.float32)]
    M, S, k, bs, m = [0 * p for p in P], [0 * p for p in P], 0, 50, score_mask()
    total = a.epochs * (a.train // bs)
    for ep in range(a.epochs):
        order, acc, loss = rng.permutation(a.train), [], []
        for i in range(0, a.train, bs):
            b = order[i:i + bs]
            x, y = X[b].astype(np.float32), Y[b]
            W1, W2 = map(quant, P)
            s, V1, V2 = forward(x, W1, W2)
            z = V2 * 0.2
            pr = np.exp(z - z.max(-1, keepdims=True)); pr /= pr.sum(-1, keepdims=True)
            hit = np.take_along_axis(pr, y[..., None], -1)[..., 0]
            loss.append(-np.log(hit[:, m] + 1e-9).mean()); acc.append((V2.argmax(-1) == y)[:, m].mean())
            g = pr.copy(); np.put_along_axis(g, y[..., None], hit[..., None] - 1, -1)
            g *= m[None, :, None] * 0.2 / (len(b) * m.sum())
            k += 1
            lr = 5e-3 * 0.5 * (1 + np.cos(np.pi * k / total)) + 1e-5
            for j, gr in enumerate(backward(x, s, V1, W2, g.astype(np.float32))):
                gr = gr / max(1., np.linalg.norm(gr))
                M[j] = .9 * M[j] + .1 * gr; S[j] = .999 * S[j] + .001 * gr * gr
                P[j] = (P[j] - lr * (M[j] / (1 - .9**k)) / (np.sqrt(S[j] / (1 - .999**k)) + 1e-8)).astype(np.float32)
        print(f'epoch {ep + 1:3d} loss {np.mean(loss):.3f} train acc {np.mean(acc):.3f} hidden rate {s.mean():.3f} {time.time() - t0:.0f}s', flush=True)
    p = int_params(*P)
    acc, conf, spk = evaluate(p, Xt, Yt)
    print(f'INTEGER model, held-out test: {100 * acc:.1f}% per time step, {spk:.1f} hidden spikes/step')
    print(conf)
    os.makedirs(os.path.dirname(a.out) or '.', exist_ok=True)
    np.savez_compressed(a.out, w1=p.w1, w2=p.w2)
    meta = dict(classes=CLASSES, vth=VTH, ku1=KU1, kv1=KV1, ku2=KU2, kv2=KV2, bin_thr=BIN_THR, dt_us=DT_US,
                test_accuracy=round(float(acc), 4), hidden_spikes_per_step=round(float(spk), 2),
                confusion=conf.tolist())
    with open(os.path.splitext(a.out)[0] + '.json', 'w') as f:
        json.dump(meta, f, indent=1)


if __name__ == '__main__':
    main()
