"""Generate test vectors for the Verilog testbenches from the Python golden model.

    python3 host/make_test_vectors.py        # writes tb/vectors/*.hex

ba_filter testbench : events in -> expected pass/fail per event (dt = 5000 us)
top testbench       : UART byte stream in -> expected filtered events out
"""
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)

from ba_filter_model import BAFilter                      # noqa: E402
from dvs_events import SceneConfig, encode_all, synthetic_scene   # noqa: E402

OUT = os.path.join(HERE, '..', 'tb', 'vectors')


def pack31(e):
    """{p, y[6:0], x[6:0], t[15:0]} exactly as the RTL buses carry it."""
    return (e.p << 30) | (e.y << 23) | (e.x << 16) | (e.t & 0xFFFF)


def write_hex(path, values, width):
    with open(path, 'w') as f:
        for v in values:
            f.write(f'{v:0{width}x}\n')


def main():
    os.makedirs(OUT, exist_ok=True)

    # --- unit vectors: 150 ms so the 16-bit timestamp wraps twice (65.5 ms)
    ev = synthetic_scene(SceneConfig(duration_us=150_000, noise_rate_hz_per_px=1.0, start_x_px=30, seed=7))
    _, dec = BAFilter(dt_us=5000).run(ev)
    write_hex(os.path.join(OUT, 'ba_in.hex'), [pack31(e) for e in ev], 8)
    write_hex(os.path.join(OUT, 'ba_expected.hex'), [int(d) for d in dec], 1)

    # --- end-to-end vectors through the UART (kept short: UART sim time adds up)
    ev2 = synthetic_scene(SceneConfig(duration_us=12_000, noise_rate_hz_per_px=1.0, start_x_px=60, seed=3))[:400]
    passed, _ = BAFilter(dt_us=5000).run(ev2)
    write_hex(os.path.join(OUT, 'top_uart_in.hex'), list(encode_all(ev2)), 2)
    write_hex(os.path.join(OUT, 'top_expected.hex'), [pack31(e) for e in passed], 8)

    with open(os.path.join(OUT, 'counts.vh'), 'w') as f:
        f.write(f'`define N_BA_EVENTS {len(ev)}\n')
        f.write(f'`define N_TOP_BYTES {len(ev2) * 5}\n')
        f.write(f'`define N_TOP_EXPECTED {len(passed)}\n')
    print(f'ba_filter: {len(ev)} events, {sum(dec)} pass | '
          f'top: {len(ev2)} events in, {len(passed)} expected out -> {os.path.normpath(OUT)}')


if __name__ == '__main__':
    main()
