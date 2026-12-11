# DVS event filter: simulation, test vectors, Vivado build and programming.
#   make vectors   regenerate golden-model test vectors (Python)
#   make sim       run all four self-checking testbenches (Icarus Verilog)
#   make wave      run tb_top and dump a VCD for GTKWave
#   make test      Python unit tests for the host tools and golden model
#   make build     synthesis + implementation + bitstream (Vivado, batch)
#   make program   load the bitstream over USB-JTAG
TBS   := tb_uart_loopback tb_aer_rx tb_ba_filter tb_top
RTL   := $(wildcard rtl/*.v)
IVFLAGS := -g2005 -Wall -I tb

.PHONY: all vectors sim wave test build program clean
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

build:
	vivado -mode batch -nojournal -log build/vivado.log -source vivado/build.tcl

program:
	vivado -mode batch -nojournal -nolog -source vivado/program.tcl

clean:
	rm -rf sim_out build vivado_project .Xil *.jou *.log
