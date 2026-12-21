"""snn_stream: replay the demo events into the SNN SoC, record its result packets and check them.

    python3 host/snn_stream.py --port /dev/ttyUSB1 --out sim_out/hw_results.csv

Press the board's reset button first: neuron state survives between runs otherwise.
The CSV has the same columns as the simulation log, so `make plot` can overlay both.
"""
import argparse
import csv
import os
import sys
import threading
import time

HEADER = 0xA5
FIELDS = ['step', 'winner', 'decision', 'events', 'hidden_spikes']


def parse_results(data: bytes, n_classes: int):
    """Decode result packets (see firmware/main.c); resynchronises on a bad checksum."""
    size, i, out = 8 + 2 * n_classes, 0, []
    while i + size <= len(data):
        p = data[i:i + size]
        x = 0
        for b in p:
            x ^= b
        if p[0] != HEADER or x:
            i += 1
            continue
        scores = [int.from_bytes(p[7 + 2 * k:9 + 2 * k], 'big', signed=True) for k in range(n_classes)]
        out.append([p[1], p[2], p[3], p[4] << 8 | p[5], p[6]] + scores)
        i += size
    return out


def load_expected(path):
    with open(path) as f:
        rows = list(csv.reader(f))
    classes = rows[0][6:]
    return classes, [[int(r[0]) & 0xFF] + [int(v) for v in r[2:]] for r in rows[1:]]


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('--port', default='/dev/ttyUSB1')
    ap.add_argument('--baud', type=int, default=2_000_000)
    ap.add_argument('--app', default='work/app')
    ap.add_argument('--out', default='sim_out/hw_results.csv')
    a = ap.parse_args()
    import serial

    classes, expected = load_expected(os.path.join(a.app, 'expected.csv'))
    with open(os.path.join(a.app, 'input_events.hex')) as f:
        payload = bytes.fromhex(f.read())
    ser = serial.Serial(a.port, a.baud, timeout=0.1)
    ser.reset_input_buffer()
    rx, done = bytearray(), threading.Event()

    def reader():
        while not done.is_set():
            rx.extend(ser.read(4096))

    th = threading.Thread(target=reader, daemon=True)
    th.start()
    for i in range(0, len(payload), 4096):
        ser.write(payload[i:i + 4096])
    ser.flush()
    time.sleep(1.0)
    done.set()
    th.join()

    got = parse_results(bytes(rx), len(classes))
    os.makedirs(os.path.dirname(a.out) or '.', exist_ok=True)
    with open(a.out, 'w', newline='') as f:
        w = csv.writer(f)
        w.writerow(FIELDS + [f'score{k}' for k in range(len(classes))])
        w.writerows([i] + r[1:] for i, r in enumerate(got))
    same = sum(g == e for g, e in zip(got, expected))
    print(f'{len(got)} result packets, model expects {len(expected)}; {same} identical')
    ok = got == expected
    print('match: ' + ('EXACT' if ok else 'DIFFERENT (was the board reset before the run?)'))
    sys.exit(0 if ok else 1)


if __name__ == '__main__':
    main()
