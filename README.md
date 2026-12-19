# FPGA / DVS Event-Processing Workstation

<!-- portfolio-context -->
**Research track — Perception.** Asynchronous sensor preprocessing using digital logic and bit-exact reference models. [Research index](https://github.com/adityamourya-hub).
<!-- /portfolio-context -->

An event camera's data, processed in real digital logic. An **Artix-7 FPGA (Basys 3)** receives asynchronous pixel events from a DVS sensor over the AER bus (or replayed over UART), removes *background-activity* noise in hardware, and streams the surviving events back to a PC. Every result is checked **bit-exactly** against a Python golden model.

**Stack:** Verilog-2005 · AMD/Xilinx Vivado · Artix-7 XC7A35T (Basys 3, 100 MHz) · DVS128-class event camera · Icarus Verilog + GTKWave · Python host tools

| | |
|---|---|
| **Robotics role** | Perception front-end: sensor interface + low-latency pre-processing before any robot software sees the data |
| **Layers covered** | Asynchronous handshakes · clock-domain crossing · streaming datapaths · BRAM · noise filtering · golden-model verification · static timing |
| **Status** | All 4 testbenches pass bit-exact; 8/8 host tests pass (re-checked 2026-12-19). No board or camera connected yet; see [Status](#status-limits-and-roadmap) |

**Contents:** [Demo](#demo-a-fresh-run-start-to-finish) · [Concepts](#concepts-in-this-project) · [Architecture](#architecture) · [The filter, step by step](#the-background-activity-filter-step-by-step) · [Verification](#how-the-design-is-verified) · [How it's done in industry](#how-professionals-build-this) · [Getting started](#getting-started) · [Roadmap](#status-limits-and-roadmap)

---

## Demo: a fresh run, start to finish

Captured by cloning this repo onto a clean Ubuntu 24.04 machine (Icarus Verilog 12.0, Python 3.12) on 2026-12-12 and running `make sim`, `make test` and `make wave`. These are **simulation results**; no Basys 3 board or DVS camera was connected.

**All four testbenches pass, bit-exact against the Python golden model; 8/8 host tests pass**

![Simulation run](docs/demo/sim_run.png)

**Top-level waveform (`tb_top.vcd`).** Events arrive as UART bytes on `RsRx`; each one goes to the background-activity filter (`decision` pulses). When `decision_pass` is high the event survives, `fo_valid` fires with its pixel coordinates, and the event is re-serialised on `RsTx`. Events without a recent neighbour are dropped and produce no TX traffic.

![Top-level waveform](docs/demo/top_waveform.png)

Reproduce both images with `bash scripts/demo/make_demo.sh`.

<!-- Hardware slot: add a photo of the Basys 3 with the 7-segment rate display running,
     and a capture from scripts/serial_monitor.sh (e.g. docs/demo/basys3_bench.jpg) here. -->

The picture below is a drawn **illustration** of the intended workstation layout, not a screenshot:

![Workstation (illustration)](docs/screen_layout.png)

---

## Concepts in this project

| Concept | What it means | Where it lives here |
|---|---|---|
| **Event camera (DVS)** | Each pixel works on its own and reports a change in log-brightness as an event `(x, y, polarity, timestamp)`. No frames: sparse data, microsecond timing, high dynamic range. Good for fast motion and low latency. | input to the whole design |
| **Background activity (BA) noise** | Pixels also fire spontaneously (leakage, shot noise). Noise events are isolated in space and time; real edges are correlated. | what `ba_filter.v` removes |
| **Spatio-temporal correlation filter** | Keep an event only if a neighbouring pixel fired within the last `dt`. The classic jAER `BackgroundActivityFilter` idea. | `ba_filter.v` |
| **AER (Address-Event Representation)** | The sensor puts the pixel address on a parallel bus and handshakes each event with REQ/ACK. | `aer_rx.v` |
| **4-phase handshake** | REQ↑ → ACK↑ → REQ↓ → ACK↓ for every event. ACK is held until the event is accepted, so a full FIFO slows the sensor instead of losing events (backpressure). | `aer_rx.v` |
| **Bundled data** | The address bus is stable from before REQ until after ACK, so only REQ needs synchronising, not every address bit. | `aer_rx.v` |
| **Metastability & 2-FF synchroniser** | A signal from another clock domain can be caught mid-transition. Two flip-flops in series give it time to settle. | REQ, UART `rx`, switches |
| **Valid/ready streaming** | Data moves between blocks only when the sender has `valid` and the receiver has `ready` (AXI-Stream style). | every module boundary |
| **FIFO** | First-in-first-out buffer that absorbs bursts between producer and consumer. | `sync_fifo.v` |
| **Block RAM (BRAM)** | On-chip memory. One read and one write port per cycle, with 1-cycle read latency. | 128 × 128 × 17-bit timestamp map |
| **Modular arithmetic for timestamps** | 16-bit microsecond timestamps wrap every 65.5 ms. `age = (t_now − t_old) mod 2¹⁶` is correct across one wrap. | `age` in `ba_filter.v` |
| **Golden model** | A simple software model that defines correct behaviour. Hardware must match it event for event. | `host/ba_filter_model.py` |
| **Self-checking testbench** | Simulation that compares outputs with expected values and prints PASS/FAIL, with no waveform reading needed. | `tb/*.v` |
| **Static timing analysis (STA)** | Checks every path meets the clock period. WNS = worst negative slack; ≥ 0 means timing is met. | `vivado/build.tcl` |
| **False path** | Tell the timing tool not to time a path, e.g. an asynchronous input before its synchroniser. | `constraints/basys3.xdc` |

---

## Architecture

```mermaid
flowchart LR
  PC1["PC<br/>stream_to_fpga.py"] -->|"UART 921600 baud<br/>5-byte packets"| URX["uart_rx<br/>(2-FF sync)"]
  URX --> PAR["uart_event_parser<br/>0xAA framing"]
  DVS["DVS128 sensor<br/>Pmod JA/JB/JC"] -->|"addr[14:0], REQ"| AER["aer_rx<br/>4-phase handshake"]
  AER -->|ACK| DVS
  TS["timestamp_gen<br/>1 µs counter"] --> MUX
  PAR --> MUX{"source mux<br/>sw0"}
  AER --> MUX
  MUX --> FIN["input FIFO"]
  FIN --> BA["ba_filter<br/>BRAM timestamp map<br/>sw1 enable · sw3:2 dt"]
  BA --> FOUT["output FIFO<br/>(drop + count on full)"]
  FOUT --> PK["event_packer"]
  PK --> UTX["uart_tx"] -->|"filtered events"| PC2["PC<br/>compare with golden model"]
  BA --> RM["rate_meter"] --> SEG["seven_seg<br/>events/s"]
  BA --> LED["LEDs: init, activity,<br/>overflow, errors, heartbeat"]
```

### Board controls

| Control | Function |
|---|---|
| `sw0` | Event source: 0 = UART replay, 1 = live AER camera |
| `sw1` | Filter on/off (off = bypass, every event passes) |
| `sw3:2` | Correlation window `dt`: 00 = 1 ms, 01 = 5 ms, 10 = 10 ms, 11 = 20 ms |
| `sw15` | 7-segment shows passed (0) or input (1) event rate |
| `btnC` | Reset (the filter map is cleared again, 164 µs) |
| LED0 / LED15 | Map cleared and ready / heartbeat |
| LED6 / LED7 / LED8 | Sticky output overflow / input overflow / framing error |

### Packet format (UART, both directions)

```text
byte 0   0xAA                      sync
byte 1   {p, x[6:0]}               polarity + column
byte 2   {0, y[6:0]}               row
byte 3   t[15:8]                   microsecond timestamp, high byte
byte 4   t[7:0]                    low byte
```

The same codec is in `rtl/event_packer.v` and `host/dvs_events.py`. `scripts/serial_monitor.sh` prints the raw bytes.

---

## The background-activity filter, step by step

The map stores, for each pixel, *the last time one of its neighbours fired* (not its own last event). That turns an 8-cell search at read time into one read:

```text
For each event e = (x, y, p, t):
  1. read  map[x][y]                              -> {valid, t_neighbour}
  2. pass  if valid AND (t − t_neighbour) mod 2^16 < dt
  3. write {1, t} into the 8 neighbours of (x, y)  (skipping cells outside the 128×128 array)
```

| Cycle | State | Work |
|---|---|---|
| 1 | `S_IDLE` | Accept event, issue BRAM read address |
| 2 | `S_READ` | BRAM read latency |
| 3 | `S_CHECK` | Compare age with `dt`, emit decision, forward event if it passed |
| 4–11 | `S_WRITE` | Stamp neighbour k = 0…7, one BRAM write per cycle |

**11 cycles per event → about 9 M events/s at 100 MHz.** After reset, `S_INIT` writes `valid = 0` to all 16,384 cells (164 µs), so stale memory can't make noise look "recent".

**Memory:** 128 × 128 × 17 bits (16-bit timestamp + valid) ≈ 272 kbit, which fits in the XC7A35T's block RAM.

**Choosing `dt`:** too short and real, slow-moving edges are dropped; too long and noise passes because some neighbour fired "recently". The offline sweep shows the trade-off:

![dt sweep](docs/dt_sweep.png)

![Filter before/after](docs/filter_before_after.png)

---

## How the design is verified

The workflow is **model first**: `host/ba_filter_model.py` defines exactly what the hardware must do, with the same neighbour order and the same modulo-2¹⁶ arithmetic. Every testbench checks the RTL against it event for event. If they ever disagree, one of them has a bug.

![RTL block diagram](docs/block_diagram.png)

| Testbench | Stimulus | Pass criterion |
|---|---|---|
| `tb_uart_loopback` | 256 bytes | Every byte returns intact |
| `tb_aer_rx` | 500 events, random asynchronous sender timing and random downstream backpressure | Every address arrives once, in order; no ACK before REQ |
| `tb_ba_filter` | 14,025 events including two 16-bit timestamp wrap-arounds | Pass/drop decision bit-exact with the model on every event; 11 cycles/event; bypass mode passes 100/100 |
| `tb_top` | UART packets → full top level → UART packets | Output stream equals the model's; no overflow or sync errors |
| Host `pytest` | Model, packet codec, vector generation | 8 tests |
| Vivado build | Synthesis → place → route | Refuses to write a bitstream if WNS < 0 at 100 MHz |
| On hardware | Stream known events with `stream_to_fpga.py` | Returned stream `match: EXACT` with the model |

Expected `make sim` output:

```
PASS tb_uart_loopback: 256 bytes
PASS tb_aer_rx: 500 events, handshake clean
PASS tb_ba_filter: 14025 events, 11671 passed, bit-exact with golden model (11 cycles/event)
PASS tb_ba_filter bypass: 100/100 passed
PASS tb_top: 400 events in, 266 out, matches golden model, no overflow/sync errors
```

---

## How professionals build this

| Area | This repo | Production practice |
|---|---|---|
| **Sensor interface** | DVS128-class parallel AER, 4-phase handshake | Modern event sensors (e.g. Prophesee/Sony IMX636, iniVation) use MIPI CSI-2 or serial links with packed event formats (EVT 2.0/3.0) at hundreds of Mev/s |
| **Noise filtering** | Nearest-neighbour BA filter, 16-bit timestamps | Same family of filters, plus on-sensor hardware filters (anti-flicker, event-rate control, trail/STC filters) and SDK software filters. Prophesee's [Metavision SDK](https://docs.prophesee.ai/stable/samples/modules/cv/noise_filtering_cpp.html) ships several activity and trail filters |
| **Throughput** | 1 event / 11 cycles, single filter instance | Pipelined (1 event/cycle), multiple banks of BRAM so neighbour writes happen in parallel, wider timestamps |
| **Output link** | UART at 921,600 baud ≈ 18 k events/s | USB 3, Gigabit Ethernet or PCIe with DMA; or processing stays on the FPGA/SoC |
| **Platform** | Standalone FPGA + PC | SoC FPGAs (Zynq, Kria) where the filter feeds ARM cores running ROS 2 directly, or custom ASIC logic inside the sensor |
| **Verification** | Self-checking Verilog testbenches + Python golden model | Same golden-model principle at larger scale: SystemVerilog/UVM or cocotb, constrained-random stimulus, functional coverage, formal property checks, CDC lint |
| **Timing closure** | Scripted Vivado build, fails on negative slack | Same practice, plus CI that tracks WNS and resource use per commit |
| **Downstream** | Filtered events back to PC | Event-based optical flow, corner tracking, visual odometry or spiking/neural networks running on the filtered stream |

---

## Repository layout

```
├── README.md
├── INTERVIEW_QA.md                design decisions, likely follow-up questions
├── Makefile                       vectors · sim · wave · test · build · program
├── rtl/
│   ├── top.v                      Basys 3 top level: datapath, switches, LEDs, display
│   ├── aer_rx.v                   DVS AER bus: REQ/ACK handshake + synchroniser
│   ├── uart_rx.v · uart_tx.v · uart_event_parser.v · event_packer.v
│   ├── ba_filter.v                background-activity filter (BRAM timestamp map)
│   └── sync_fifo.v · timestamp_gen.v · rate_meter.v · seven_seg.v · pulse_stretch.v
├── tb/                            self-checking testbenches + golden vectors
├── host/                          Python: golden model, event codec, vectors, streaming, plots, tests
├── vivado/                        create_project · build (fails on negative slack) · program
├── constraints/basys3.xdc         pinout, 100 MHz clock, false paths for async inputs
├── scripts/                       tool install, serial monitor, demo capture
└── docs/                          block diagram, filter before/after, dt sweep, demo images
```

---

## Getting started

### Simulation (open-source, runs anywhere)

```bash
bash scripts/install_tools.sh     # iverilog, GTKWave, pyserial, pytest, numpy, matplotlib
make sim                          # all testbenches (regenerates golden vectors first)
make wave && gtkwave sim_out/tb_top.vcd
make test                         # Python host tests
```

### Hardware build (needs Vivado)

```bash
make build        # vivado -mode batch -source vivado/build.tcl → bitstream + reports; refuses on negative slack
grep -A3 "Design Timing Summary" build/post_route_timing.rpt   # WNS / TNS / WHS
make program      # USB-JTAG
```

GUI route: `vivado -mode gui -source vivado/create_project.tcl`, then Run Synthesis → Run Implementation → Generate Bitstream.

### Run it

```bash
# Replay synthetic events through the hardware: sw0=0 (UART), sw1=1 (filter on), sw3:2=01 (5 ms)
python3 host/stream_to_fpga.py --port /dev/ttyUSB1 --synthetic --dt 5000
# → "match: EXACT": hardware output equals the golden model

# Live camera: sw0=1, then flip sw1 and sw3:2 and watch the rate display

# Sweep dt offline
python3 host/visualize_events.py --sweep --out docs/dt_sweep.png
```

### Commands worth knowing

```bash
iverilog -g2005 -I tb -o sim.vvp tb/tb_top.v rtl/*.v && vvp sim.vvp
source /tools/Xilinx/Vivado/<version>/settings64.sh
report_timing_summary / report_utilization / report_cdc     # Vivado Tcl
ls /dev/ttyUSB*                    # Basys 3: ttyUSB0 = JTAG, ttyUSB1 = UART (usually)
bash scripts/serial_monitor.sh /dev/ttyUSB1
```

---

## Things that bit me

| Symptom | Cause | Fix |
|---|---|---|
| Random wrong bytes on UART at high rate | Async `rx` sampled without a synchroniser (metastability) | 2-FF synchroniser before any logic |
| Missed/duplicated AER events | REQ sampled asynchronously; ACK raised before data captured | Synchronise REQ, sample data after it, ACK only once accepted |
| Noise passes right after reset | BRAM holds stale data / zeros look "recent" | Clear the map after reset (164 µs) + valid bit per cell |
| Isolated events pass after long idle | 16-bit timestamps wrap every 65.5 ms | Documented limitation; wider timestamps or age-out sweep |
| Timing fails on async inputs | STA tries to time unconstrained async ports | `set_false_path` from synchronised inputs only |
| Board receives nothing | Opened ttyUSB0 (JTAG) instead of ttyUSB1 (UART) | Use the second FTDI port |
| Output drops events in AER mode | UART is far slower than the sensor | Count drops; a real system would use USB 3/Ethernet |

---

## Status, limits and roadmap

**Works:** complete RTL datapath, bit-exact verification against the golden model, scripted Vivado flow with timing gate, host streaming and comparison tools.

**Honest limits**

- Not yet run on a physical Basys 3 or camera.
- The camera interface targets DVS128-class parallel AER; another sensor needs a new `aer_rx.v` and packet format.
- 16-bit timestamps wrap every 65.5 ms, so after long idle periods isolated noise can alias as "recent".
- UART output (~18 k events/s) is far below the filter's ~9 M events/s; fine for evaluation, not for recording everything.
- 11 cycles per event, not pipelined.
- Vivado's free licensing changed in 2026; `scripts/install_tools.sh` prints current details.

**Roadmap (in order)**

1. Run on the Basys 3 with UART replay; add the photo and `match: EXACT` capture.
2. Add a cocotb testbench driving the same golden model, with randomised `dt` and coordinates.
3. Age-out sweep (or 24-bit timestamps) to remove wrap-around aliasing; measure the BRAM cost.
4. Pipeline the filter: split the map into banks so the 8 neighbour writes happen in fewer cycles.
5. Port to a Zynq/Kria board: AXI-Stream filter + DMA to Linux, then publish events into ROS 2.
6. Add a refractory-period / hot-pixel filter stage and compare against the BA filter on recorded datasets.

---

## Where to study each concept

| Topic | Study |
|---|---|
| Digital design, FSMs, FIFOs, CDC | Handbook ch. 5 (embedded) and 14.3 (real-time) |
| Event cameras and their noise | Handbook ch. 6 (sensor dictionary: event camera); Gallego et al., *Event-based Vision: A Survey* |
| Signal processing, filters | Handbook ch. 6.3 |
| Verification and testing methodology | Handbook ch. 18.2 |

## Related projects

Part of a set that shares one [workstation](https://github.com/adityamourya-hub/workstation) (its CI runs these testbenches): [exploration_amr](https://github.com/adityamourya-hub/exploration_amr) · [lidar_imu_sensor](https://github.com/adityamourya-hub/lidar_imu_sensor) · [gps_spoofing_detection](https://github.com/adityamourya-hub/gps_spoofing_detection) · [microros-obstacle-rover](https://github.com/adityamourya-hub/microros-obstacle-rover).

## Docs

- [`INTERVIEW_QA.md`](INTERVIEW_QA.md) — design decisions and likely follow-up questions
- [`docs/`](docs/) — block diagram, filter before/after, dt sweep, screen layout
