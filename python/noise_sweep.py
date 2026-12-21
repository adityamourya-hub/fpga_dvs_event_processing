"""Does the noise filter help the network? Accuracy against noise rate, filter on and off.

One network per arm, each trained the same way on its own input (filtered / raw), so neither
arm is tested on input it was not trained for.   python3 python/noise_sweep.py
"""
import argparse
import csv
import os
import subprocess
import sys

import train
from export_app import load

HERE = os.path.dirname(os.path.abspath(__file__))


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('--raw-model', default='work/raw')
    ap.add_argument('--out', default='docs/results/noise_sweep.csv')
    ap.add_argument('--n', type=int, default=200)
    a = ap.parse_args()
    if not os.path.exists(os.path.join(a.raw_model, 'model.npz')):
        subprocess.check_call([sys.executable, os.path.join(HERE, 'train.py'), '--no-filter', '--train', '9000',
                               '--out', os.path.join(a.raw_model, 'model.npz')])
    arms = [('filter on', load('apps/motion'), True), ('filter off', load(a.raw_model), False)]
    rows = [['noise_hz_per_px'] + [f'{n}: {k}' for n, _, _ in arms for k in ('accuracy', 'input spikes/step')]]
    for hz in (0.05, 0.2, 0.5, 1.0, 2.0, 3.0, 5.0):
        row = [hz]
        for _, p, f in arms:
            X, Y = train.dataset(a.n, 555_000, (hz, hz), use_filter=f)
            row += [round(float(train.evaluate(p, X, Y)[0]), 4), round(float(X.sum(-1).mean()), 2)]
        print(row, flush=True)
        rows.append(row)
    os.makedirs(os.path.dirname(a.out), exist_ok=True)
    with open(a.out, 'w', newline='') as f:
        csv.writer(f).writerows(rows)


if __name__ == '__main__':
    main()
