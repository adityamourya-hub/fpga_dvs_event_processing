#!/usr/bin/env bash
# Regenerates docs/demo/*.png from a real run (needs iverilog, python3, pytest, matplotlib, pillow).
set -euo pipefail
cd "$(dirname "$0")/../.."
mkdir -p docs/demo
{ echo '$ make sim'; make sim; echo; echo '$ make test'; make test | tail -5; } > /tmp/sim_run.txt 2>&1
python3 scripts/demo/term2png.py /tmp/sim_run.txt docs/demo/sim_run.png \
  --title 'fpga_dvs_event_processing: four self-checking testbenches + host unit tests' --width 120
make wave > /dev/null
python3 scripts/demo/vcd2png.py sim_out/tb_top.vcd docs/demo/top_waveform.png \
  --signals tb_top.dut.RsRx tb_top.dut.uev_valid tb_top.dut.f_in_valid tb_top.dut.decision tb_top.dut.decision_pass \
            tb_top.dut.fo_valid tb_top.dut.fo_x tb_top.dut.fo_y tb_top.dut.tx_byte tb_top.dut.RsTx \
  --t0 360000 --t1 640000 --dec \
  --title 'tb_top.vcd (Icarus): events arrive over UART, BA filter decides pass/drop, passed events are re-sent on TX'
