"""visualize_events: event frames before and after the background-activity filter.

    python3 host/visualize_events.py --out docs/filter_before_after.png
    python3 host/visualize_events.py --sweep --out docs/dt_sweep.png
"""
import argparse

import matplotlib
matplotlib.use('Agg')
import matplotlib.pyplot as plt  # noqa: E402
import numpy as np  # noqa: E402

from ba_filter_model import BAFilter, score  # noqa: E402
from dvs_events import SceneConfig, event_frame, synthetic_scene  # noqa: E402


def before_after(out, dt=5000):
    ev = synthetic_scene(SceneConfig(duration_us=300_000, noise_rate_hz_per_px=1.0, start_x_px=20))
    passed, dec = BAFilter(dt_us=dt).run(ev)
    s = score(ev, dec)
    t0, t1 = 200_000, 233_000                     # one 33 ms "frame"
    fig, axes = plt.subplots(1, 2, figsize=(10, 5))
    for ax, evs, title in ((axes[0], ev, f'Raw DVS events ({sum(t0 <= e.t < t1 for e in ev)})'),
                           (axes[1], passed, f'After BA filter, dt = {dt // 1000} ms '
                                             f'({sum(t0 <= e.t < t1 for e in passed)})')):
        img = event_frame(evs, t0, t1)
        ax.imshow(np.clip(img, -2, 2), cmap='bwr', vmin=-2, vmax=2, origin='lower', interpolation='nearest')
        ax.set_title(title, fontsize=10)
        ax.set_xticks([]); ax.set_yticks([])
    fig.suptitle(f"Synthetic scene: moving bar + 1 Hz/pixel background noise.  "
                 f"Signal kept {s['signal_kept_pct']:.1f}%, noise removed {s['noise_removed_pct']:.1f}%",
                 fontsize=10)
    fig.text(0.5, 0.02, 'red = ON events, blue = OFF events (33 ms window)', ha='center', fontsize=8)
    fig.tight_layout(rect=(0, 0.04, 1, 0.95))
    fig.savefig(out, dpi=120)
    print('wrote', out)


def sweep(out):
    ev = synthetic_scene(SceneConfig(duration_us=300_000, noise_rate_hz_per_px=1.0, start_x_px=20))
    dts = [250, 500, 1000, 2000, 5000, 10000, 20000, 50000]
    kept, removed = [], []
    for dt in dts:
        s = score(ev, BAFilter(dt_us=dt).run(ev)[1])
        kept.append(s['signal_kept_pct']); removed.append(s['noise_removed_pct'])
        print(f'dt {dt:>6} us: signal kept {kept[-1]:5.1f}%  noise removed {removed[-1]:5.1f}%')
    fig, ax = plt.subplots(figsize=(7, 4))
    ax.semilogx(dts, kept, 'o-', label='signal kept %')
    ax.semilogx(dts, removed, 's-', label='noise removed %')
    for d in (1000, 5000, 10000, 20000):
        ax.axvline(d, color='grey', lw=0.5, ls=':')
    ax.set_xlabel('correlation window dt [us]  (dotted = the four switch settings)')
    ax.set_ylabel('%')
    ax.set_title('BA filter trade-off on synthetic data (Python golden model)', fontsize=10)
    ax.grid(alpha=0.3)
    ax.legend()
    fig.tight_layout()
    fig.savefig(out, dpi=120)
    print('wrote', out)


if __name__ == '__main__':
    ap = argparse.ArgumentParser()
    ap.add_argument('--out', default='filter_before_after.png')
    ap.add_argument('--sweep', action='store_true')
    ap.add_argument('--dt', type=int, default=5000)
    a = ap.parse_args()
    sweep(a.out) if a.sweep else before_after(a.out, a.dt)
