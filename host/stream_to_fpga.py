"""stream_to_fpga: send events to the Basys 3 over USB-UART and collect what comes back.

    pip install pyserial
    python3 host/stream_to_fpga.py --port /dev/ttyUSB1 --synthetic --dt 5000
    python3 host/stream_to_fpga.py --port /dev/ttyUSB1 --csv recording.csv

The Basys 3 FTDI chip enumerates as TWO serial ports: the first is JTAG, the second
(usually /dev/ttyUSB1) is the UART. Set the board switches to match --dt:
    sw0 = 0 (UART source), sw1 = 1 (filter on), sw3:2 = 00 1 ms | 01 5 ms | 10 10 ms | 11 20 ms

After the run, the FPGA output is compared with the Python golden model event-by-event.
"""
import argparse
import sys
import threading
import time

from ba_filter_model import BAFilter, score
from dvs_events import PACKET_LEN, SceneConfig, decode_stream, encode, load_csv, synthetic_scene

DT_SWITCH = {1000: '00', 5000: '01', 10000: '10', 20000: '11'}


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('--port', default='/dev/ttyUSB1')
    ap.add_argument('--baud', type=int, default=921600)
    ap.add_argument('--csv', help='events file (x,y,p,t_us,signal)')
    ap.add_argument('--synthetic', action='store_true', help='generate a moving bar + noise')
    ap.add_argument('--dt', type=int, default=5000, choices=sorted(DT_SWITCH))
    ap.add_argument('--max-events', type=int, default=20000)
    args = ap.parse_args()

    import serial   # pyserial; imported here so the rest of the module works without it

    events = load_csv(args.csv) if args.csv else synthetic_scene(SceneConfig(start_x_px=0))
    events = events[:args.max_events]
    print(f'{len(events)} events to send; set switches sw3:2 = {DT_SWITCH[args.dt]}, sw1 = 1, sw0 = 0')

    ser = serial.Serial(args.port, args.baud, timeout=0.2)
    ser.reset_input_buffer()
    rx = bytearray()
    done = threading.Event()

    def reader():
        while not done.is_set():
            rx.extend(ser.read(4096))

    th = threading.Thread(target=reader, daemon=True)
    th.start()
    t0 = time.time()
    payload = b''.join(encode(e) for e in events)
    for i in range(0, len(payload), 4096):          # chunked so Ctrl-C stays responsive
        ser.write(payload[i:i + 4096])
    ser.flush()
    time.sleep(0.5 + len(payload) * 10 / args.baud)  # let the last packets come back
    done.set()
    th.join()
    elapsed = time.time() - t0

    hw = list(decode_stream(bytes(rx)))
    expected, decisions = BAFilter(dt_us=args.dt).run(events)
    exp_keys = [(e.x, e.y, e.p, e.t & 0xFFFF) for e in expected]
    hw_keys = [(e.x, e.y, e.p, e.t) for e in hw]

    print(f'sent {len(events)} events in {elapsed:.1f} s ({len(events) / elapsed:.0f} ev/s, UART-limited)')
    print(f'FPGA returned {len(hw)} events; golden model expects {len(expected)}')
    print('match: ' + ('EXACT' if hw_keys == exp_keys else 'DIFFERENT (check switch settings / dt)'))
    if any(e.signal is not None for e in events):
        s = score(events, decisions)
        print(f"model on this data: signal kept {s['signal_kept_pct']:.1f}%, "
              f"noise removed {s['noise_removed_pct']:.1f}%")
    sys.exit(0 if hw_keys == exp_keys else 1)


if __name__ == '__main__':
    main()
