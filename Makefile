# DVS event filter: simulation, test vectors, Vivado build and programming.
#   make vectors   regenerate golden-model test vectors (Python)
#   make sim       run all four self-checking testbenches (Icarus Verilog)
#   make wave      run tb_top and dump a VCD for GTKWave
#   make test      Python unit tests for the host tools and golden model
#   make build     synthesis + implementation + bitstream (Vivado, batch)
#   make program   load the bitstream over USB-JTAG
#
# Spiking motion classifier (rtl/snn, rtl/soc, firmware, python, apps):
#   make train               retrain the network and export apps/motion (minutes, numpy only)
#   make create_application app=motion     select an application, compile its firmware
#   make sim_snn             SNN alone against the integer model (seconds)
#   make simulate [STEPS=40] whole SoC: UART in -> filter -> SNN -> RISC-V -> UART out
#   make build_ice40         yosys + nextpnr + icepack for the iCEBreaker (iCE40UP5K)
#   make psimulate           simulate the synthesised iCE40 netlist (first 5 steps)
#   make prog_ice40          write the bitstream to the iCEBreaker
#   make build_soc           same SoC for the Basys 3 (Vivado)
#   make listen PORT=...     stream the demo to the board and record the results
#   make plot                reference vs simulation vs hardware figures
TBS   := tb_uart_loopback tb_aer_rx tb_ba_filter tb_top
RTL   := $(wildcard rtl/*.v)
IVFLAGS := -g2005 -Wall -I tb

.PHONY: all vectors sim wave test build program clean train create_application sim_snn simulate build_ice40 psimulate \
        prog_ice40 build_soc listen plot
all: sim

vectors:
	python3 host/make_test_vectors.py

sim: vectors
	@mkdir -p sim_out
	@for tb in $(TBS); do \
	  iverilog $(IVFLAGS) -o sim_out/$$tb.vvp tb/$$tb.v $(RTL) || exit 1; \
	  (cd tb && vvp -n ../sim_out/$$tb.vvp) | grep -E "PASS|FAIL|MISMATCH" ; \
	done

wave: vectors
	@mkdir -p sim_out
	iverilog $(IVFLAGS) -DDUMP -o sim_out/tb_top_wave.vvp tb/tb_top.v tb/dump.v $(RTL)
	cd tb && vvp -n ../sim_out/tb_top_wave.vvp > /dev/null
	@echo "open with: gtkwave sim_out/tb_top.vcd"

test:
	cd host && python3 -m pytest -q
	cd python && python3 -m pytest -q

build:
	vivado -mode batch -nojournal -log build/vivado.log -source vivado/build.tcl

program:
	vivado -mode batch -nojournal -nolog -source vivado/program.tcl

# ---------------------------------------------------------------- spiking motion classifier
app     ?= motion
STEPS   ?=
PORT    ?= /dev/ttyUSB1
# system Yosys/nextpnr if present, else the pip packages yowasp-yosys / yowasp-nextpnr-ice40
YOSYS   ?= $(shell command -v yosys || echo yowasp-yosys)
NEXTPNR ?= $(shell command -v nextpnr-ice40 || echo yowasp-nextpnr-ice40)
ICEPACK ?= $(shell command -v icepack || echo yowasp-icepack)
SOC_RTL := rtl/ba_filter.v rtl/ts_map_spram.v rtl/uart_rx.v rtl/uart_tx.v rtl/uart_event_parser.v rtl/aer_rx.v \
           rtl/timestamp_gen.v $(wildcard rtl/snn/*.v) rtl/soc/bram_fifo.v rtl/soc/dvs_soc.v \
           $(wildcard third_party/serv/*.v)
ICE40_CELLS ?= $(firstword $(wildcard $(dir $(YOSYS))../share/yosys/ice40/cells_sim.v) \
                 $(shell python3 -c "import yowasp_yosys,os;print(os.path.join(os.path.dirname(yowasp_yosys.__file__),'share/ice40/cells_sim.v'))" 2>/dev/null))
APP_FILES = $(wildcard apps/$(app)/*)

train:
	python3 python/train.py --train 9000 --epochs 30 --out apps/$(app)/model.npz
	python3 python/export_app.py --app apps/$(app)

create_application:
	@test -d apps/$(app) || { echo "no such application: apps/$(app)"; exit 1; }
	rm -rf work/app && mkdir -p work/app sim_out && cp $(APP_FILES) work/app/
	$(MAKE) -C firmware APP=../work/app

work/app/firmware.hex:
	$(MAKE) create_application app=$(app)

sim_snn: work/app/firmware.hex
	@mkdir -p sim_out
	iverilog -g2005 -I work/app -o sim_out/tb_snn_core.vvp sim/tb_snn_core.v rtl/snn/*.v
	@vvp -n sim_out/tb_snn_core.vvp | tee sim_out/tb_snn_core.log | grep -E "PASS|FAIL|MISMATCH"; grep -q PASS sim_out/tb_snn_core.log

simulate: work/app/firmware.hex
	@mkdir -p sim_out
	iverilog -g2005 -I work/app -o sim_out/tb_soc.vvp sim/tb_soc.v $(SOC_RTL)
	@vvp -n sim_out/tb_soc.vvp $(if $(STEPS),+steps=$(STEPS)) | tee sim_out/tb_soc.log | grep -E "PASS|FAIL|MISMATCH|ready"; grep -q PASS sim_out/tb_soc.log

build_ice40: work/app/firmware.hex
	@mkdir -p build
	$(YOSYS) -q -l build/yosys.log -p "read_verilog -D ICE40_PRIMITIVES -I work/app $(SOC_RTL) rtl/soc/top_icebreaker.v; synth_ice40 -device u -dsp -abc9 -top top_icebreaker -json build/dvs_snn.json"
	$(NEXTPNR) -q --up5k --package sg48 --json build/dvs_snn.json --pcf constraints/icebreaker.pcf \
	  --asc build/dvs_snn.asc --log build/nextpnr.log --report build/nextpnr.json --seed 1
	$(ICEPACK) build/dvs_snn.asc build/dvs_snn.bin
	@grep -A 22 "Device utilisation" build/nextpnr.log | sed 's/^Info: *//'; grep "Max frequency" build/nextpnr.log | tail -1

# post-synthesis simulation of the SoC (everything except the PLL and pins) with the iCE40 cell models
psimulate: work/app/firmware.hex
	@mkdir -p build sim_out
	$(YOSYS) -q -l build/yosys_gate.log -p "read_verilog -D ICE40_PRIMITIVES -I work/app $(SOC_RTL); chparam -set MAP_IMPL \"SPRAM\" dvs_soc; synth_ice40 -device u -dsp -abc9 -top dvs_soc; write_verilog -noattr build/dvs_soc_gate.v"
	iverilog -g2012 -DGATE_LEVEL -DNO_ICE40_DEFAULT_ASSIGNMENTS -I work/app -o sim_out/tb_soc_gate.vvp sim/tb_soc.v rtl/uart_rx.v rtl/uart_tx.v \
	  build/dvs_soc_gate.v $(ICE40_CELLS)
	@vvp -n sim_out/tb_soc_gate.vvp +steps=$(or $(STEPS),5) | tee sim_out/tb_soc_gate.log | grep -E "PASS|FAIL|MISMATCH"; grep -q PASS sim_out/tb_soc_gate.log

prog_ice40:
	iceprog build/dvs_snn.bin

build_soc: work/app/firmware.hex
	@mkdir -p build
	vivado -mode batch -nojournal -log build/vivado_soc.log -source vivado/build_soc.tcl

listen:
	python3 host/snn_stream.py --port $(PORT) --out sim_out/hw_results.csv

plot:
	python3 python/plot_results.py

clean:
	rm -rf work sim_out build vivado_project .Xil *.jou *.log
