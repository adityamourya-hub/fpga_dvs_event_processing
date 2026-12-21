# DVS background-activity filter for Basys 3

A Verilog filter for a 128 × 128 event stream. Each event carries a pixel
address, polarity and timestamp. The filter keeps an event when a nearby
pixel has fired recently. It can receive events over a parallel AER
handshake or replay timestamped packets over UART.

[Filter RTL](rtl/ba_filter.v) · [Python model](host/ba_filter_model.py) · [Tests](host/test_host.py) · [Run locally](#getting-started)

**Verification scope.** Four RTL testbenches and eight host tests cover
the simulated design. The Basys 3 is the build target. Vivado timing,
physical camera input and on-board UART replay remain unverified here.
The [Arty A7 spiking-neuron project](https://github.com/adityamourya-hub/neuromorphic-lif-pipeline)
is a separate design.

## Why write to the neighbours?

![A rejected event writes its timestamp to eight adjacent cells. An adjacent event 2 ms later passes, one exactly 5 ms later fails, and a repeated event on the same pixel fails.](docs/neighbour-map.svg)

Start with an empty map. The event at (50, 50) fails because no neighbour
has fired yet. It still writes 1000 µs to the eight surrounding cells.
The next event needs only **one lookup** at its own address. The test
is strict, so an age of exactly 5000 µs fails a 5000 µs window.

Run the three cases independently from the repository root with Python
and NumPy installed.

```bash
PYTHONPATH=host python3 - <<'PYTHON'
from ba_filter_model import BAFilter
from dvs_events import Event

for x, t in [(51, 3000), (51, 6000), (50, 1100)]:
    model = BAFilter(dt_us=5000)
    model.process(Event(50, 50, 1, 1000))
    print(model.process(Event(x, 50, 1, t)))  # True, False, False
PYTHON
```

## Simulation captures

Captured by cloning this repo onto a clean Ubuntu 24.04 machine (Icarus Verilog 12.0,
Python 3.12) on 2026-12-12 and running `make sim`, `make test` and `make wave`.
These are **simulation results**; no Basys 3 board or DVS camera was connected.

**All four RTL testbenches and eight host tests passed.** The filter test compares each decision against Python-generated vectors.

![Simulation run](docs/demo/sim_run.png)

**Top-level waveform (`tb_top.vcd`).** Events arrive as UART bytes on `RsRx`; each one is
handed to the background-activity filter (`decision` pulses). When `decision_pass` is high
the event survives, `fo_valid` fires with its pixel coordinates, and the event is
re-serialised on `RsTx`. Events without a recent neighbour are dropped and produce no TX traffic.

![Top-level waveform](docs/demo/top_waveform.png)

Reproduce both images with `bash scripts/demo/make_demo.sh`.

The following illustration shows the intended bench layout.

![Workstation (illustration)](docs/screen_layout.png)

## What it does

A DVS pixel doesn't send frames — it emits an event `(x, y, polarity, timestamp)` whenever its brightness changes. The data is sparse and microsecond-timed, which is great, except pixels also fire spontaneously: that's *background activity* noise.

The [top level](rtl/top.v) selects one of two inputs with `sw[0]`.
AER uses a four-phase request/acknowledge handshake. UART packets carry
the original timestamp, so replay speed does not determine the filter window.

- **Filter.** With a 100 MHz target and 11 cycles per event, the filter alone could process about 9.1 million events/s without stalls. Each entry has one valid bit and a 16-bit timestamp. Ages wrap every 65,536 µs, so a stale entry can look recent after a long idle period.
- **Output.** A five-byte packet at 921,600 baud with 8N1 framing costs 50 serial bits. That limits the nominal return path to about 18,432 events/s. A full output FIFO discards further results and latches LED 6. This flag indicates loss without counting how many events were lost.

![Filter before/after](docs/filter_before_after.png)

## How the design is verified

The [filter testbench](tb/tb_ba_filter.v) checks individual decisions and bypass mode. The [top-level testbench](tb/tb_top.v) checks UART packets through the full design. Separate tests cover the [AER handshake](tb/tb_aer_rx.v) and [UART loopback](tb/tb_uart_loopback.v).

![RTL block diagram](docs/block_diagram.png)
```
rtl/
├── top.v                   Basys 3 top level: datapath, switches, LEDs, display
├── aer_rx.v                DVS AER bus: REQ/ACK handshake + synchronizer
├── uart_rx.v / uart_tx.v / uart_event_parser.v / event_packer.v
├── ba_filter.v             background-activity filter (BRAM timestamp map)
├── sync_fifo.v / timestamp_gen.v / rate_meter.v / seven_seg.v / pulse_stretch.v
tb/                         self-checking testbenches + golden vectors
host/                       Python: golden model, test vectors, streaming, plots
vivado/                     scripted synth → place → route → bitstream (fails on negative slack)
constraints/basys3.xdc      pinout, 100 MHz clock, false paths for async inputs
```

## Getting started

### Simulation (open-source, runs anywhere)

```bash
bash scripts/install_tools.sh     # iverilog, GTKWave, pyserial, pytest, numpy, matplotlib
make sim                          # all testbenches
make wave && gtkwave sim_out/tb_top.vcd
make test                         # Python host tests
```

Expected:

```
PASS tb_uart_loopback: 256 bytes
PASS tb_aer_rx: 500 events, handshake clean
PASS tb_ba_filter: 14025 events, 11671 passed, bit-exact with golden model (11 cycles/event)
PASS tb_ba_filter bypass: 100/100 passed
PASS tb_top: 400 events in, 266 out, matches golden model, no overflow/sync errors
```

### Proposed hardware build (Vivado)

```bash
mkdir -p build
make build        # vivado -mode batch -source vivado/build.tcl
                 # → bitstream + timing/utilization reports; refuses on negative slack
grep -A3 "Design Timing Summary" build/post_route_timing.rpt   # WNS / TNS / WHS
make program      # USB-JTAG programming, or use Vivado Hardware Manager
```

Or the GUI route: `vivado -mode gui -source vivado/create_project.tcl`, then Run Synthesis → Run Implementation → Generate Bitstream.

### Board checks after programming

Board LEDs: LED0 on means the filter map is cleared, LED15 blinks as a heartbeat. Switches: `sw0` selects AER vs UART input, `sw1` filter on/off, `sw3:2` selects the time window `dt` (four settings).

```bash
# Replay recorded/synthetic events through the hardware:
# sw0=0 (UART source), sw1=1 (filter on), sw3:2=01 (5 ms window)
python3 host/stream_to_fpga.py --port /dev/ttyUSB1 --synthetic --dt 5000
# Expected for a lossless run with matching settings: "match: EXACT"

# Live camera: sw0=1, then flip sw1 and sw3:2 to compare on the rate display

# Sweep dt offline:
python3 host/visualize_events.py --sweep --out docs/dt_sweep.png
```

![dt sweep](docs/dt_sweep.png)

## Commands worth knowing

```bash
mkdir -p sim_out
make vectors
iverilog -g2005 -I tb -o sim_out/top.vvp tb/tb_top.v rtl/*.v && (cd tb && vvp -n ../sim_out/top.vvp)
vivado -mode batch -source vivado/build.tcl
vivado -mode gui -source vivado/create_project.tcl
source /tools/Xilinx/Vivado/<version>/settings64.sh
# In the Vivado Tcl console, run report_timing_summary, report_utilization and report_cdc
ls /dev/ttyUSB*                    # Basys 3: ttyUSB0 = JTAG, ttyUSB1 = UART (usually)
bash scripts/serial_monitor.sh /dev/ttyUSB1   # raw hex of returned events: AA xx yy tt tt
```

## Verification checklist

- **Golden model + bit-exact comparison:** 14,025 events including two 16-bit timestamp wrap-arounds — the RTL must match the model on every one
- **Protocol testbench:** the AER sender uses random asynchronous timing and random downstream backpressure; every address must arrive once, in order, with no ACK before REQ
- **End to end:** UART packets → full top level → UART packets, compared with the model
- **Pending timing check.** WNS ≥ 0 at 100 MHz after route — the build script won't write a bitstream otherwise
- **Pending board check.** stream known events and confirm the returned stream matches the model exactly

## Troubleshooting

| Symptom | Cause | Fix |
|---|---|---|
| Random wrong bytes on UART at high rate | Async `rx` sampled without a synchronizer (metastability) | 2-FF synchronizer before any logic |
| Missed/duplicated AER events | REQ sampled asynchronously; ACK raised before data captured | Synchronize REQ, sample data after it, ACK only once accepted |
| Noise passes right after reset | BRAM map holds stale data / zeros look "recent" | Clear the map after reset (164 µs) + valid bit per cell |
| Isolated events pass after long idle | 16-bit timestamps wrap every 65.5 ms | Documented limitation; wider timestamps or age-out sweep |
| Timing fails on async inputs | STA tries to time unconstrained async ports | `set_false_path` from synchronized inputs only |
| Board receives nothing | Opened ttyUSB0 (JTAG) instead of ttyUSB1 (UART) | Use the second FTDI port |
| Output drops events in AER mode | UART is far slower than the sensor | Check LED 6 and reduce the rate or use a faster link |
