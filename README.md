# RISC-V-controlled spiking motion classifier for DVS event streams

An event camera stream goes in; which way things are moving comes out. The design
cleans a 128 × 128 DVS stream with a background-activity filter, classifies the motion
with an event-driven **spiking neural network**, and is run by a tiny **RISC-V** core
([SERV](https://github.com/olofk/serv)) executing C firmware. It fits in 39% of the logic
of a low-power **Lattice iCE40UP5K** and shares its RTL with a **Basys 3** target.

```
UART events ─► parser ─┐                                              ┌─► scores ─► SERV RV32I ─► UART results
                       ├─► FIFO ─► noise filter ─► 8×8×2 binning ─► SNN (128-32-6)      │
AER camera ──► aer_rx ─┘                                              ◄── configuration ┴─► LEDs
```

- **Noise filter:** one lookup and up to eight writes per event, 11 clocks, [RTL](rtl/ba_filter.v).
- **SNN core:** two dense layers of current-based leaky integrate-and-fire neurons, int8 weights, 16-bit
  state, shift-only leaks and no multipliers. A silent input costs 2 clocks and touches no synapse, [RTL](rtl/snn/snn_core.v).
- **RISC-V firmware:** configures the hardware, then does argmax, debouncing and result packets. 604 bytes, [C](firmware/main.c).
- **Six classes:** right, left, down, up, clockwise, counter-clockwise. Bar contrast is random, so polarity alone does not give the answer away.

The structure (application folders, RISC-V controller, open iCE40 flow, reference/simulation/hardware
comparison) is modelled on [SYNtzulu](https://github.com/gianlucaleone/SYNtzulu), an SNN processor for biosignals.
The RTL, firmware and training code here were written for this project; no SYNtzulu code is included.

[SNN design figures](docs/snn/README.md) cover feedforward and recurrent networks, spiking UniFormer, training curves and an MNIST quantization example.

## Status

| | |
|---|---|
| Integer model, SNN RTL and full SoC agree bit for bit | ✅ 366 steps × 6 scores, RTL simulation |
| Synthesised iCE40 netlist agrees too | ✅ first 3 steps, post-synthesis simulation |
| iCE40UP5K place and route | ✅ 28.4 MHz achieved, 24 MHz needed |
| Basys 3 SoC (Vivado timing, bitstream) | ⏳ script provided, not run |
| Any run on a physical board, live camera, measured power | ⏳ not done |
| Real camera recordings | ⏳ not done: training and test data are **synthetic** |

## Results

![Six output membrane traces: the RTL simulation lies exactly on the reference, and the class on screen has the highest score](docs/results/ref-vs-sim-vs-hw.png)

One 3 s stream with six motions. The network needs time to change its mind: after a switch the debounced
decision was right after 140 to 310 ms. `make listen` adds a hardware trace to this figure.

**97.6% of time steps correct** with the bit-exact integer model on 300 held-out synthetic streams, not
counting the first 0.2 s after each change of motion. Most remaining errors swap the two rotations.

<img src="docs/results/confusion.png" width="420" alt="Confusion matrix">

**The noise filter earns its place.** Two networks, trained the same way, one on filtered and one on raw events.
At 1 event/s per pixel, twice the highest noise seen in training, accuracy is 97.9% with the filter and 52.4% without.
Beyond 2 events/s per pixel the filter is overwhelmed as well.

<img src="docs/results/noise_sweep.png" width="620" alt="Accuracy against noise with filter on and off">

### Device utilisation (iCE40UP5K, Yosys 0.72 + nextpnr)

| Resource | Used | Total | % |
|---|---|---|---|
| ICESTORM_LC | 2085 | 5280 | 39 |
| ICESTORM_RAM | 20 | 30 | 66 |
| ICESTORM_SPRAM | 2 | 4 | 50 |
| ICESTORM_DSP | 0 | 8 | 0 |
| ICESTORM_PLL | 1 | 1 | 100 |

### Activity instead of power

![SNN activity](docs/results/activity_profile_24MHz.png)

The SNN is busy for 27 µs of every 8192 µs step on average (39 µs at most), a 0.34% duty cycle at sensor speed.
This is cycle-accurate simulation, **not a power figure**. The clock is not gated yet, so SERV and the clock tree keep
running between steps; gating them is the obvious next step. To measure power on an iCEBreaker, put a small shunt resistor in
the core supply and read the voltage across it with an oscilloscope.

## Quick start

```bash
bash scripts/install_tools.sh             # Icarus, RISC-V GCC, Yosys/nextpnr (pip builds), Python packages

make create_application app=motion        # copy weights, compile the firmware
make sim_snn                              # SNN alone, seconds
make simulate STEPS=30                    # whole SoC, under a minute; without STEPS about 7 minutes
make psimulate STEPS=3                    # same test on the synthesised iCE40 netlist
make plot                                 # figures (needs a full `make simulate`)
```

```
PASS tb_snn_core: 366 steps x 6 scores bit-exact, 658 cycles/step mean, 935 max
PASS tb_soc: 366 steps bit-exact through UART + RISC-V, no FIFO overflow, SNN busy 241344 of 17706515 cycles
```

**On an iCEBreaker** (untested so far; needs `iceprog`):

```bash
make build_ice40 && make prog_ice40
# press the user button to reset, then:
make listen PORT=/dev/ttyUSB1             # streams the demo at 2 Mbaud; expect "match: EXACT"
```

**On a Basys 3** (untested so far; needs Vivado): `make build_soc` writes `build/soc/dvs_snn_soc.bit`.
For a live camera set `APP_SRC_AER` to 1 in `work/app/app.h`, re-run `make -C firmware`, and rebuild.

## Train your own

```bash
make train                                # about a minute: 9000 streams, BPTT in plain numpy
make create_application app=motion && make sim_snn
python3 python/noise_sweep.py             # the filter on/off comparison
```

An application is a folder in `apps/`: `model.npz` + `model.json` (trained network), and generated from them
`weights.hex`, `config.vh` (hardware size), `app.h` (firmware configuration), the demo stream and its expected results.
`python/export_app.py` writes them. The hidden layer must be a power of two, with 2 to 8 classes. 32 and 64 hidden neurons are
tested in simulation; only 32 has been placed and routed on the iCE40.

**Neuron update, once per 8.192 ms step** ([model](python/snn_model.py)):

```
U += Σ w           for inputs that spiked
V  = V − (V >> 3) + U      hidden: if V ≥ 64 → spike, V = 0      output: V is the class score
U  = U − (U >> 2)
```

An input spikes when its 16 × 16-pixel cell collected at least 2 events of one polarity in the step. Steps are cut by
the event timestamps, so replay speed never changes the result.

**Known limits.** Time only advances when events arrive, and quiet gaps longer than 65.5 ms are not visible in the
16-bit timestamps. Neuron state survives until reset, so reset the board before comparing against the reference.

## Repository map

```
rtl/snn/            event_binner.v, snn_core.v
rtl/soc/            dvs_soc.v (registers, SERV, FIFO), iCEBreaker and Basys 3 tops
rtl/                noise filter, AER, UART and the original filter-only Basys 3 top
firmware/           C firmware, linker script
python/             scenes, integer model, training, export, plots, tests
apps/motion/        trained application
sim/                SNN and SoC testbenches        tb/  filter-only testbenches
host/               golden filter model, board streaming tools
third_party/serv/   SERV RISC-V core, see THIRD_PARTY.md
```

---

# The noise filter on its own

The original filter-only design (`rtl/top.v`) still builds and is tested separately. It keeps an event when a nearby
pixel has fired recently, and takes events over a parallel AER handshake or timestamped UART packets.

[Filter RTL](rtl/ba_filter.v) · [Python model](host/ba_filter_model.py) · [Tests](host/test_host.py) · [Run locally](#getting-started)

**Verification scope.** Four RTL testbenches and eight host tests cover the simulated design. Vivado timing, physical
camera input and on-board UART replay remain unverified here.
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
make test                         # Python host and SNN tests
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
