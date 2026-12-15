# FPGA / DVS Event-Processing Workstation

<!-- portfolio-context -->
**Research track — Perception.** Asynchronous sensor preprocessing using digital logic and bit-exact reference models. [Research index](https://github.com/adityamourya-hub).
<!-- /portfolio-context -->


A hardware project that puts an event camera's data through real digital logic: an **Artix-7 FPGA (Basys 3)** receives asynchronous events from a DVS sensor over the AER bus, filters out background-activity noise in hardware, and streams the survivors back to a PC — verified bit-exactly against a Python golden model.

**Stack:** Verilog · Xilinx/AMD Vivado · Artix-7 XC7A35T (Basys 3, 100 MHz) · DVS128-class event camera · Icarus Verilog + GTKWave · Python host tools.

## Demo: a fresh run, start to finish

Captured by cloning this repo onto a clean Ubuntu 24.04 machine (Icarus Verilog 12.0,
Python 3.12) on 2026-12-12 and running `make sim`, `make test` and `make wave`.
These are **simulation results**; no Basys 3 board or DVS camera was connected.

**All four testbenches pass, bit-exact against the Python golden model; 8/8 host tests pass**

![Simulation run](docs/demo/sim_run.png)

**Top-level waveform (`tb_top.vcd`).** Events arrive as UART bytes on `RsRx`; each one is
handed to the background-activity filter (`decision` pulses). When `decision_pass` is high
the event survives, `fo_valid` fires with its pixel coordinates, and the event is
re-serialised on `RsTx`. Events without a recent neighbour are dropped and produce no TX traffic.

![Top-level waveform](docs/demo/top_waveform.png)

Reproduce both images with `bash scripts/demo/make_demo.sh`.

<!-- Hardware slot: add a photo of the Basys 3 with the 7-segment rate display running,
     and a capture from scripts/serial_monitor.sh (e.g. docs/demo/basys3_bench.jpg) here. -->

The picture below is a drawn **illustration** of the intended workstation layout, not a screenshot:

![Workstation (illustration)](docs/screen_layout.png)

## What it does

A DVS pixel doesn't send frames — it emits an event `(x, y, polarity, timestamp)` whenever its brightness changes. The data is sparse and microsecond-timed, which is great, except pixels also fire spontaneously: that's *background activity* noise.

The design on this board:

- **Two input paths** (switch `sw0`): live events from the sensor's **AER bus** (address + 4-phase REQ/ACK handshake, properly synchronized), or recorded events replayed over **USB-UART** — replay is what makes results reproducible
- **Background-activity filter:** an event passes only if one of its 8 neighbours fired within the last `dt` microseconds. Real edges are correlated in space and time; noise is isolated. A 128 × 128 timestamp map lives in block RAM — one read and eight writes per event, 11 clock cycles, ~9 M events/s at 100 MHz
- **Output:** passed events stream back over UART; a 7-segment display shows events/s; LEDs show activity, overflow and errors

![Filter before/after](docs/filter_before_after.png)

## How the design is verified

The workflow is model-first: `host/ba_filter_model.py` is a Python golden model that defines exactly what the hardware must do, and every testbench checks the RTL against it **event for event**.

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

### Hardware build (needs Vivado)

```bash
make build        # vivado -mode batch -source vivado/build.tcl
                 # → bitstream + timing/utilization reports; refuses on negative slack
grep -A3 "Design Timing Summary" build/post_route_timing.rpt   # WNS / TNS / WHS
make program      # USB-JTAG programming, or use Vivado Hardware Manager
```

Or the GUI route: `vivado -mode gui -source vivado/create_project.tcl`, then Run Synthesis → Run Implementation → Generate Bitstream.

### Run it

Board LEDs: LED0 on means the filter map is cleared, LED15 blinks as a heartbeat. Switches: `sw0` selects AER vs UART input, `sw1` filter on/off, `sw3:2` selects the time window `dt` (four settings).

```bash
# Replay recorded/synthetic events through the hardware:
# sw0=0 (UART source), sw1=1 (filter on), sw3:2=01 (5 ms window)
python3 host/stream_to_fpga.py --port /dev/ttyUSB1 --synthetic --dt 5000
# → "match: EXACT": hardware output equals the golden model

# Live camera: sw0=1, then flip sw1 and sw3:2 to compare on the rate display

# Sweep dt offline:
python3 host/visualize_events.py --sweep --out docs/dt_sweep.png
```

![dt sweep](docs/dt_sweep.png)

## Commands worth knowing

```bash
iverilog -g2005 -I tb -o sim.vvp tb/tb_top.v rtl/*.v && vvp sim.vvp
vivado -mode batch -source vivado/build.tcl
vivado -mode gui -source vivado/create_project.tcl
source /tools/Xilinx/Vivado/<version>/settings64.sh
report_timing_summary / report_utilization / report_cdc   # Vivado Tcl reports
ls /dev/ttyUSB*                    # Basys 3: ttyUSB0 = JTAG, ttyUSB1 = UART (usually)
bash scripts/serial_monitor.sh /dev/ttyUSB1   # raw hex of returned events: AA xx yy tt tt
```

## How it's tested

- **Golden model + bit-exact comparison:** 14,025 events including two 16-bit timestamp wrap-arounds — the RTL must match the model on every one
- **Protocol testbench:** the AER sender uses random asynchronous timing and random downstream backpressure; every address must arrive once, in order, with no ACK before REQ
- **End to end:** UART packets → full top level → UART packets, compared with the model
- **Static timing:** WNS ≥ 0 at 100 MHz after route — the build script won't write a bitstream otherwise
- **On hardware:** stream known events and confirm the returned stream matches the model exactly

## Things that bit me

| Symptom | Cause | Fix |
|---|---|---|
| Random wrong bytes on UART at high rate | Async `rx` sampled without a synchronizer (metastability) | 2-FF synchronizer before any logic |
| Missed/duplicated AER events | REQ sampled asynchronously; ACK raised before data captured | Synchronize REQ, sample data after it, ACK only once accepted |
| Noise passes right after reset | BRAM map holds stale data / zeros look "recent" | Clear the map after reset (164 µs) + valid bit per cell |
| Isolated events pass after long idle | 16-bit timestamps wrap every 65.5 ms | Documented limitation; wider timestamps or age-out sweep |
| Timing fails on async inputs | STA tries to time unconstrained async ports | `set_false_path` from synchronized inputs only |
| Board receives nothing | Opened ttyUSB0 (JTAG) instead of ttyUSB1 (UART) | Use the second FTDI port |
| Output drops events in AER mode | UART is far slower than the sensor | Count drops; a real system would use USB3/Ethernet |

## Honest limitations

- The camera interface is built for a DVS128-class parallel AER bus — adapting to a different sensor means changing `aer_rx.v` and the packet format
- 16-bit timestamps wrap every 65.5 ms, so very long idle periods can let isolated noise through
- UART output caps throughput well below what the AER input can deliver; fine for evaluation, not for recording everything
- Vivado ML Standard (free tier) covers the Artix-7 35T; note that Vivado's free licensing changed in 2026 — `scripts/install_tools.sh` prints the current details

## Docs

- [`INTERVIEW_QA.md`](INTERVIEW_QA.md) — design decisions and likely follow-up questions
- [`docs/`](docs/) — screen layout, block diagram, filter before/after, dt sweep
