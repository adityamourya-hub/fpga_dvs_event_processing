# fpga_dvs_event_processing

Motion classification on a dynamic vision sensor event stream, in Verilog. Hardware filters background activity, bins events into fixed time steps and runs a two-layer spiking network. A SERV RV32I core with C firmware configures the datapath, selects the class and reports results over UART. Targets are the iCEBreaker (iCE40UP5K) and the Basys 3.

The repository also contains the noise filter as a separate Basys 3 design. See [FILTER.md](FILTER.md).

Status: the integer model, RTL and SoC agree bit for bit in simulation, and the iCE40 design places and routes. No version has run on a physical board, no live camera has been connected and no power has been measured. Training and test data are synthetic.

## Datapath

    UART events --> parser --+
                             +--> FIFO --> ba_filter --> event_binner --> snn_core --> scores
    AER camera ---> aer_rx --+                                                           |
                                     configuration <-- SERV + firmware <--- Wishbone ----+
                                                             |
                                                       UART, LEDs

- `ba_filter` keeps one timestamp per pixel, written by that pixel's eight neighbours. An event passes if a neighbour fired within the correlation window. Each event takes 11 clocks: one read and up to eight writes.
- `event_binner` counts events in 8 x 8 cells by 2 polarities, 128 inputs, over steps of 8.192 ms. Two count memories alternate, so counting continues while the network scans the previous step. Step boundaries come from event timestamps, so results do not depend on replay speed.
- `snn_core` evaluates 128 inputs, 32 hidden and 6 output neurons, one synapse per clock. Weights are signed 8-bit, state is 16-bit saturating, and leaks are shifts. It uses no multipliers. An input that did not spike costs two clocks.
- Firmware performs argmax, debounces the decision and sends one packet per step. The next step does not start until firmware has acknowledged the previous result. If this backs up into the FIFO, the overflow flag latches.

Per step, for each neuron:

    U += sum(w)                     for inputs that spiked
    V  = V - (V >> 3) + U           hidden: V >= 64 emits a spike and clears V; output: V is the score
    U  = U - (U >> 2)

The register map is in the header of [`rtl/soc/dvs_soc.v`](rtl/soc/dvs_soc.v) and the result packet in [`firmware/main.c`](firmware/main.c).

## Build and test

`scripts/install_tools.sh` installs the toolchain on Debian or Ubuntu. It uses sudo and adds the user to the dialout group, so review it first.

    make create_application app=motion   # select weights, build firmware (riscv64-unknown-elf-gcc)
    make sim_snn                         # network RTL against the integer model
    make simulate STEPS=30               # SoC through UART and firmware
    make sim test                        # filter test benches, Python unit tests
    make build_ice40                     # Yosys, nextpnr, icepack

`make simulate` without STEPS runs all 366 steps and is much slower. `make psimulate STEPS=3` simulates the synthesized iCE40 netlist.

Board targets, not yet exercised: `make prog_ice40` and `make listen PORT=...` for the iCEBreaker, and `make build_soc` with Vivado for the Basys 3.

| Check | Result |
|---|---|
| `make sim_snn` | 366 steps x 6 scores bit-exact. 658 clocks per step on average, 935 at most |
| `make sim` | Filter matches its Python model on 14,025 events. UART, AER and top-level benches pass |
| `make simulate` | 366 steps bit-exact through UART and firmware, no FIFO overflow |
| `make psimulate STEPS=3` | 3 steps bit-exact on the synthesized netlist |
| `make build_ice40` | 2,085 of 5,280 logic cells, 20 of 30 block RAMs, 2 of 4 SPRAMs, 28.4 MHz estimated against a 24 MHz requirement |

## Accuracy

Classes are translation in four directions and rotation in two. The integer model classifies 97.6% of time steps correctly on 300 held-out synthetic streams, excluding the first 200 ms after each change of motion. After a change, the debounced output took 140 to 310 ms to settle in the example stream.

![Accuracy against background noise](docs/results/noise_sweep.png)

Two networks were trained, one on filtered and one on unfiltered events. At 1 noise event per second per pixel they reach 97.9% and 52.4%. At 5 events the filtered network falls to 24.5%. The data are in [noise_sweep.csv](docs/results/noise_sweep.csv).

These figures come from the generator in `python/scenes.py`. They do not predict accuracy on camera recordings.

    make train                       # NumPy only, rewrites apps/motion
    python3 python/noise_sweep.py

An application is a directory under `apps/` with trained weights, generated configuration and a reference stream. The hidden size must be a power of two and the class count between 2 and 8. Only 32 hidden neurons have been placed and routed.

## Limitations

- Timestamps are 16-bit microseconds. A silent gap longer than 65.5 ms is not visible to the binner, and an old map entry can alias as recent in the filter.
- Time advances only when events arrive.
- Neuron state persists until reset. Reset before comparing a run with the reference.
- The clock is not gated between steps. The network is active for 0.34% of the time at sensor speed, but this does not translate into a power figure.

## Attribution

`third_party/serv/` is an unmodified copy of [SERV](https://github.com/olofk/serv) by Olof Kindgren, under ISC and Apache-2.0. See [THIRD_PARTY.md](THIRD_PARTY.md). The project structure follows [SYNtzulu](https://github.com/gianlucaleone/SYNtzulu) (Leone et al., IEEE TCAS-I 2024, [doi:10.1109/TCSI.2024.3450966](https://doi.org/10.1109/TCSI.2024.3450966)). None of its code is included. `docs/snn/` contains reference figures about other networks. They do not describe this design.

No license file is included for the project's own code.
