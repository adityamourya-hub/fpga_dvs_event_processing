# FPGA motion classification from DVS events

A RISC-V core and a spiking neural network classify six motion patterns from a 128 × 128 dynamic vision sensor (DVS) event stream. The FPGA filters isolated events, groups the rest by position and polarity, and sends six scores to [SERV](https://github.com/olofk/serv) for the final decision.

**97.6% timestep accuracy** on synthetic test streams after excluding the first 200 ms of each motion. The design uses **39% of iCE40UP5K logic cells** after place and route. Physical board and live camera tests are pending.

[Quick start](#quick-start) · [Results](#results) · [Training](#train-your-own) · [Standalone filter](FILTER.md) · [SNN figures](#snn-design-figures)

## Architecture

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

## Status

| Verification | Evidence |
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

Run these commands from the repository root on a Debian or Ubuntu system with Git, Make and pip. Review [the installer](scripts/install_tools.sh) first. It uses sudo, installs Python packages and adds your user to the dialout group.

```bash
bash scripts/install_tools.sh
make create_application app=motion
make sim_snn                # Compare all 366 steps with the integer model
make simulate STEPS=30      # Short UART and firmware check
```

### Full verification

Run the full SoC simulation before plotting. The final command checks three steps on the synthesized netlist and requires the iCE40 simulation cells.

```bash
make simulate
make plot
make psimulate STEPS=3
```

Expected output from `make sim_snn` and the full `make simulate` run

```text
PASS tb_snn_core: 366 steps x 6 scores bit-exact, 658 cycles/step mean, 935 max
PASS tb_soc: 366 steps bit-exact through UART + RISC-V, no FIFO overflow, SNN busy 241344 of 17706515 cycles
```

### Board builds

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

## Standalone noise filter

The [filter guide](FILTER.md) covers the neighbour timestamp map, UART and AER inputs, waveforms and Basys 3 switch settings. Run `make sim` and `make test` to check the filter separately from the classifier.

## Repository map

```
rtl/snn/            event_binner.v, snn_core.v
rtl/soc/            dvs_soc.v (registers, SERV, FIFO), iCEBreaker and Basys 3 tops
rtl/                noise filter, AER, UART and the original filter-only Basys 3 top
firmware/           C firmware, linker script
python/             scenes, integer model, training, export, plots, tests
apps/motion/        trained application
sim/                SNN and SoC testbenches
tb/                 filter-only testbenches
host/               golden filter model, board streaming tools
third_party/serv/   SERV RISC-V core, see THIRD_PARTY.md
```

## SNN design figures

The feedforward example below is closest to the implemented 128 → 32 → 6 network. The remaining slides show related designs and experiments. The MNIST scores and training curves describe separate experiments. [Open the annotated figures](docs/snn/README.md).

### Feedforward network

![Flattened spikes pass through dense hidden and output layers with second-order LIF neurons](docs/snn/feedforward.jpg)

<details>
<summary>From video to events</summary>

![Four stages from video conversion and dataset validation to SNN training, FPGA implementation and evaluation](docs/snn/workflow.jpg)

Converting video into events provides a way to test models before connecting a camera. The workflow separates conversion quality from classifier accuracy and hardware power consumption.

</details>

<details>
<summary>Spiking UniFormer</summary>

![Patch and position embeddings followed by local convolution and global spiking self-attention](docs/snn/uniformer.jpg)

UniFormer retains spatial structure by grouping inputs into patches. Local blocks combine nearby features, while global attention relates distant patches using binary query, key and value vectors.

</details>

<details>
<summary>Training curves</summary>

![ClearML development and training curves for accuracy, F1, loss, precision and recall](docs/snn/training.jpg)

The slide describes supervised training with backpropagation through time and Adam. Training metrics level off while development metrics fluctuate, which makes development F1 useful for comparing checkpoints.

</details>

<details>
<summary>Recurrent hardware</summary>

![UART spike reader, control unit, weight ROMs, state RAMs, LIF neurons and output decoder](docs/snn/recurrent.jpg)

The recurrent design stores weights in 4-bit ROM and membrane voltages in 8-bit RAM. The motion classifier uses 8-bit weights and 16-bit state.

</details>

<details>
<summary>MNIST quantization and control</summary>

![MNIST model size and accuracy by bit width alongside the controller states from idle through prediction](docs/snn/mnist.jpg)

In this MNIST example, moving from 32 to 4 bits cuts weight storage from 357,600 to 44,700 bytes. Accuracy falls by 0.34 percentage points, from 96.69% to 96.35%. At 2 bits it drops to 30.84%.

</details>
