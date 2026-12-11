# Project 5: Deeper Interview Q&A (FPGA / DVS event processing)

> The workstation walkthrough is in [README.md](README.md). Adapt every answer to the design you actually built.

## 30-second pitch

> "An event camera sends one event per pixel brightness change instead of frames. On an Artix-7 I built the sensor
> interface (an AER handshake receiver) and a background-activity noise filter that keeps an event only if a
> neighbouring pixel fired within a few milliseconds. I verified it bit-exact against a Python golden model, closed timing
> at 100 MHz in Vivado, and streamed recorded events through the board to check the hardware matched the model."

## Design decisions

**1. Why filter on an FPGA and not on the PC?**
Latency and bandwidth. The FPGA sits next to the sensor and can drop noise *before* it uses link bandwidth or CPU time.
DVS noise is often a large share of all events in dim scenes. It also processes every event in fixed time (11 cycles),
with no OS jitter.

**2. How does the background-activity filter work, and why that memory layout?**
Each event *writes* its timestamp into its 8 neighbours' cells and *reads* its own cell. If the stored timestamp is
younger than `dt`, a neighbour fired recently, so the event passes. That is one read and eight writes per event, with no search at read
time. The map is 128 × 128 cells × 17 bits ({valid, 16-bit timestamp}), which is about 278 Kbit and fits in block RAM
(roughly 8.5–9 of the 50 BRAM36 tiles on the XC7A35T, estimated).

**3. Why the valid bit and the clear-after-reset?**
BRAM powers up with zeros. Without a valid bit, a zero timestamp near t = 0 looks "recent" and noise passes. The filter
also walks the memory once after reset (16,384 cycles, 164 µs) to clear it.

**4. What is the timestamp wrap issue?**
Timestamps are 16-bit microseconds and wrap every 65.5 ms. Age is computed modulo 2¹⁶, so a *single* wrap is handled.
But a cell untouched for a multiple of 65.5 ms can alias as "recent". Fixes are wider timestamps (more BRAM) or a background
sweep that invalidates old cells. I documented it rather than hid it.

**5. How do you choose `dt`?** It's a trade-off (see `docs/dt_sweep.png`, synthetic data):

| dt | signal kept | noise removed |
|---|---|---|
| 1 ms | ~61 % | ~96 % |
| 5 ms | ~99 % | ~90 % |
| 20 ms | ~100 % | ~72 % |

Short windows also kill slow-moving edges. Long windows let noise correlate by chance. 5 ms suited this scene. The switches let you change it live.

**6. Explain the AER handshake and the clock-domain crossing.**
4-phase: the sensor drives the address, then raises REQ. The receiver synchronizes REQ through 2 flip-flops, samples the
address (bundled data, stable until ACK), and raises ACK only once the event is accepted downstream. The sensor drops REQ,
and the receiver drops ACK. Only REQ crosses clock domains as a control signal. The data is protected by the protocol, not by
synchronizing all 15 bits. Delaying ACK is natural backpressure: the sensor waits instead of losing events.

**7. Why two input paths (AER and UART)?**
Live sensors are not repeatable, and recorded data is. The UART path replays recordings *with their original timestamps*,
so the hardware result is independent of UART speed and can be compared bit-exactly with the golden model.

**8. Why drop at the output FIFO instead of stalling?**
In AER mode the sensor can produce millions of events/s, but UART carries about 18 k events/s. Stalling the filter would
back up into the sensor and distort timing, so the design drops at the slow output and *counts* the drops (sticky LED).
A real system would use USB 3, Ethernet or a soft-core DMA.

**9. How did you verify it?**
- A golden model in Python and bit-exact comparison on 14,025 events, including wrap-around
- Self-checking testbenches that print PASS/FAIL, not "look at the waveform"
- A protocol checker in the AER testbench (no ACK without REQ), with random async timing and random backpressure
- An end-to-end test through the real top level, including the UART
- On hardware: the same comparison over the serial port (`match: EXACT`)

**10. What do the timing reports tell you?**
WNS (worst negative slack) and TNS for setup, and WHS for hold. Any negative value means some path may fail at 100 MHz.
The build script exits before writing a bitstream if WNS < 0. Async inputs are given `set_false_path`, but *only* because
they are synchronized first. Putting a false path on an unsynchronized input hides a real bug.

## Likely follow-up questions

- *Throughput limit?* 11 cycles/event gives about 9 Mev/s. To go faster, pipeline the reads and writes (dual-port BRAM: read the next
  event while writing neighbours), or split the array into banks so all 8 writes happen in one cycle.
- *Why Verilog and not HLS?* The logic is control-heavy and small, and cycle-exact behaviour matters for the handshake. HLS
  would suit the arithmetic parts of a larger pipeline (e.g. optical flow on events).
- *Other event-processing blocks?* Refractory filter (per-pixel dead time), hot-pixel masks, event-to-frame accumulation,
  time surfaces for feature detection, and spiking neural network front-ends.
- *How does this relate to robotics?* Event cameras have microsecond latency and high dynamic range: good for fast
  drones and for high-speed obstacle detection. Noise filtering is the first stage of any such pipeline.

## Your results (fill in from your build and board)

| Item | Value |
|---|---|
| WNS / TNS / WHS after route | ___ / ___ / ___ ns |
| LUT / FF / BRAM utilization | ___ / ___ / ___ |
| Hardware vs golden model (`stream_to_fpga.py`) | match: ___ |
| Live sensor: input vs passed event rate (filter on) | ___ / ___ ev/s |
