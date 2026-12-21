"""Figures for the README from logged results. Hardware traces appear only if a board run was recorded.

    make simulate && make plot            (make listen first to add the hardware trace)
"""
import csv
import json
import os

import matplotlib
matplotlib.use('Agg')
import matplotlib.pyplot as plt
import numpy as np

INK, MUTED, GRID = '#0b0b0b', '#52514e', '#e1e0d9'
BLUE, ORANGE, AQUA = '#2a78d6', '#eb6834', '#1baf7a'
OUT, CLK = 'docs/results', 24e6
plt.rcParams.update({'font.size': 10, 'axes.edgecolor': GRID, 'axes.labelcolor': MUTED, 'text.color': INK,
                     'xtick.color': MUTED, 'ytick.color': MUTED, 'axes.spines.top': False, 'axes.spines.right': False,
                     'axes.grid': True, 'grid.color': GRID, 'grid.linewidth': 0.6, 'axes.axisbelow': True,
                     'axes.titlelocation': 'left', 'axes.titlesize': 11, 'savefig.dpi': 130, 'legend.frameon': False})


def table(path):
    with open(path) as f:
        rows = list(csv.reader(f))
    return rows[0], np.array(rows[1:], float)


def save(fig, name):
    fig.savefig(os.path.join(OUT, name), facecolor='white', bbox_inches='tight')
    plt.close(fig)


def scores():
    head, ref = table('work/app/expected.csv')
    names, label = head[6:], ref[:, 1].astype(int)
    runs = [('reference (integer model)', ref[:, 6:], BLUE, 4.5, 0.45)]
    for tag, f, col in (('RTL simulation', 'sim_out/sim_results.csv', INK), ('hardware', 'sim_out/hw_results.csv', ORANGE)):
        if os.path.exists(f):
            runs.append((tag, table(f)[1][:, 5:], col, 1.0, 1))
    t = np.arange(len(ref)) * 8.192e-3
    fig, ax = plt.subplots(len(names), 1, figsize=(11, 1.55 * len(names)), sharex=True)
    for k, a in enumerate(ax):
        on = label == k
        a.fill_between(t, 0, 1, where=on, transform=a.get_xaxis_transform(), color=GRID, alpha=0.8, lw=0, step='mid')
        for tag, v, col, lw, al in runs:
            a.plot(t[:len(v)], v[:, k], color=col, lw=lw, alpha=al, label=tag, solid_capstyle='round')
        a.set_title(names[k])
    ax[-1].set_xlabel('event time (s), one point per 8.192 ms step')
    ax[len(names) // 2].set_ylabel('output membrane V (16-bit integer)')
    h, lab = ax[0].get_legend_handles_labels()
    h.append(plt.Rectangle((0, 0), 1, 1, color=GRID)); lab.append('this motion is on screen')
    fig.legend(h, lab, loc='lower center', bbox_to_anchor=(0.5, 1.0), ncol=4)
    fig.tight_layout()
    save(fig, 'ref-vs-sim-vs-hw.png')


def activity():
    _, act = table('sim_out/snn_activity.csv')
    c = act[:, 1]
    us = c / CLK * 1e6
    step_us = 8192
    fig, ax = plt.subplots(1, 2, figsize=(11, 3.2), gridspec_kw={'width_ratios': [2, 1]})
    n0, n = 100, 6                                     # SNN active windows on the event time axis
    x, y = [0], [0]
    for i in range(n):
        x += [i * step_us, i * step_us, i * step_us + us[n0 + i], i * step_us + us[n0 + i]]
        y += [0, 1, 1, 0]
    ax[0].plot(np.array(x + [n * step_us]) / 1000, y + [0], color=BLUE, lw=1.5)
    ax[0].set_yticks([0, 1], ['idle', 'active']); ax[0].set_ylim(-0.1, 1.25)
    ax[0].set_xlabel('real time (ms) at sensor speed, steps 100 to 105')
    ax[0].set_title(f'SNN active {us.mean():.0f} µs per 8192 µs step ({100 * us.mean() / step_us:.2f}% duty)')
    ax[1].hist(us, 24, color=BLUE, rwidth=0.88)
    ax[1].set_xlabel('active time per step (µs)'); ax[1].set_ylabel('steps')
    ax[1].set_title('Sparser input, shorter step')
    fig.tight_layout()
    save(fig, 'activity_profile_24MHz.png')
    return us


def noise():
    h, d = table(os.path.join(OUT, 'noise_sweep.csv'))
    fig, a = plt.subplots(figsize=(7.5, 3.8))
    a.axvspan(0.05, 0.5, color=GRID, alpha=0.6, lw=0)
    a.text(0.158, 40, 'noise range\nused in training', ha='center', color=MUTED, fontsize=9)
    for col, c, name in ((1, BLUE, 'filter on'), (3, ORANGE, 'filter off')):
        a.plot(d[:, 0], 100 * d[:, col], color=c, lw=2, marker='o', ms=7, mec='white', mew=1.5, label=name)
        k = 4
        a.annotate(name, (d[k - (col == 3), 0], 100 * d[k - (col == 3), col]), xytext=(10, 8), textcoords='offset points', color=INK)
    a.axhline(100 / 6, color=MUTED, lw=1, ls=':'); a.text(0.055, 18.5, 'chance', ha='left', color=MUTED, fontsize=9)
    a.set_xscale('log'); a.set_xticks(d[:, 0], [f'{v:g}' for v in d[:, 0]]); a.minorticks_off()
    a.set_ylim(0, 104); a.set_xlabel('background noise (events/s per pixel)'); a.set_ylabel('correct time steps (%)')
    fig.tight_layout()
    save(fig, 'noise_sweep.png')


def confusion():
    m = json.load(open('work/app/model.json'))
    c = np.array(m['confusion'], float)
    c = 100 * c / c.sum(1, keepdims=True)
    fig, a = plt.subplots(figsize=(4.8, 4.4))
    a.imshow(c, cmap='Blues', vmin=0, vmax=100); a.grid(False)
    for i in range(len(c)):
        for j in range(len(c)):
            a.text(j, i, f'{c[i, j]:.1f}', ha='center', va='center', color='white' if c[i, j] > 60 else INK, fontsize=9)
    a.set_xticks(range(len(c)), m['classes']); a.set_yticks(range(len(c)), m['classes'])
    a.set_xlabel('network says'); a.set_ylabel('true motion')
    a.set_title(f"Held-out steps, % of row ({100 * m['test_accuracy']:.1f}% overall)")
    fig.tight_layout()
    save(fig, 'confusion.png')


if __name__ == '__main__':
    os.makedirs(OUT, exist_ok=True)
    scores()
    us = activity()
    confusion()
    if os.path.exists(os.path.join(OUT, 'noise_sweep.csv')):
        noise()
    print(f'figures in {OUT}; SNN active time mean {us.mean():.1f} us, max {us.max():.1f} us')
